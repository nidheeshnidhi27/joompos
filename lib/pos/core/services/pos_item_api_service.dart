import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../shared/models/models.dart';
import '../storage/pos_repository.dart';
import 'pos_auth_api_service.dart';

/// REST API client for Simple POS Items endpoints:
/// - `GET    /api/v1/items`            (list with optional filters, always `business_id`)
/// - `POST   /api/v1/items/store`      (create item, always `business_id`)
/// - `GET    /api/v1/items/{id}`       (get single item, always `business_id`)
/// - `PUT    /api/v1/items/{id}`       (update item, always `business_id`)
/// - `DELETE /api/v1/items/{id}`       (delete/deactivate item, always `business_id`)
/// - `POST   /api/v1/items/{id}/image` (multipart `file` upload, always `business_id`)
/// - `DELETE /api/v1/items/{id}/image` (delete image, always `business_id`)
class PosItemApiService {
  static const String baseUrl = PosAuthApiService.baseUrl;
  static const String hostOrigin = 'https://test.tokyotoro.uk';
  static const Duration _timeout = Duration(seconds: 25);

  Uri _buildUri(
    String path, {
    required int businessId,
    Map<String, String>? extraQuery,
  }) {
    final params = <String, String>{
      'business_id': businessId.toString(),
      ...?extraQuery,
    };
    return Uri.parse('$baseUrl$path').replace(queryParameters: params);
  }

  Map<String, String> _authHeaders(String accessToken, {bool jsonBody = false}) => {
        'Authorization': 'Bearer $accessToken',
        'Accept': 'application/json',
        if (jsonBody) 'Content-Type': 'application/json',
      };

  /// `GET https://test.tokyotoro.uk/api/v1/items?business_id=<id>`
  Future<List<PosItem>> listItems({
    required String accessToken,
    required int businessId,
    int? categoryId,
    bool? activeOnly,
    bool? isActive,
    String? search,
    String? skuBarcode,
    int? page,
    int? limit,
  }) async {
    final extra = <String, String>{
      if (categoryId != null) 'category_id': categoryId.toString(),
      if (activeOnly != null) 'active_only': activeOnly.toString(),
      if (isActive != null) 'is_active': isActive.toString(),
      if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
      if (skuBarcode != null && skuBarcode.trim().isNotEmpty)
        'sku_barcode': skuBarcode.trim(),
      if (page != null) 'page': page.toString(),
      if (limit != null) 'limit': limit.toString(),
    };

    try {
      final uri = _buildUri('/items', businessId: businessId, extraQuery: extra);
      final res = await http
          .get(uri, headers: _authHeaders(accessToken))
          .timeout(_timeout);

      debugPrint(
        '[POS-ITEM] GET $uri -> ${res.statusCode}${res.statusCode >= 400 ? ' body=${res.body}' : ''}',
      );
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final rawList = _extractList(decoded);
      final items = rawList
          .whereType<Map<String, dynamic>>()
          .map((m) => _parseItem(m, fallbackBusinessId: businessId))
          .toList();
      items.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      return items;
    } on PosApiException {
      rethrow;
    } on SocketException catch (e) {
      throw PosApiException(
        message: 'Could not reach server (${e.message}). Check your internet connection.',
        isNetworkError: true,
      );
    } on TimeoutException {
      throw const PosApiException(
        message: 'Server request timed out. Please try again.',
        isNetworkError: true,
      );
    } catch (e) {
      throw PosApiException(message: 'Failed to load items: $e');
    }
  }

  /// `GET https://test.tokyotoro.uk/api/v1/items/{id}?business_id=<id>`
  Future<PosItem> getItem({
    required String accessToken,
    required int businessId,
    required int itemId,
  }) async {
    try {
      final uri = _buildUri('/items/$itemId', businessId: businessId);
      final res = await http
          .get(uri, headers: _authHeaders(accessToken))
          .timeout(_timeout);

      debugPrint(
        '[POS-ITEM] GET $uri -> ${res.statusCode}${res.statusCode >= 400 ? ' body=${res.body}' : ''}',
      );
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final dataMap = _extractObject(decoded);
      return _parseItem(dataMap, fallbackBusinessId: businessId);
    } on PosApiException {
      rethrow;
    } on SocketException catch (e) {
      throw PosApiException(
        message: 'Could not reach server (${e.message}).',
        isNetworkError: true,
      );
    } on TimeoutException {
      throw const PosApiException(
        message: 'Server request timed out.',
        isNetworkError: true,
      );
    } catch (e) {
      throw PosApiException(message: 'Failed to load item: $e');
    }
  }

  /// `POST https://test.tokyotoro.uk/api/v1/items/store?business_id=<id>`
  /// Passing [taxRateOverride] = `null` tells the backend to inherit the business default tax rate.
  Future<PosItem> createItem({
    required String accessToken,
    required int businessId,
    required PosItem item,
    double? taxRateOverride,
    bool useExplicitTaxRate = true,
  }) async {
    final cleanSku = item.skuBarcode.trim();
    final payload = <String, dynamic>{
      'business_id': businessId,
      'category_id': item.categoryId,
      'name': item.name.trim(),
      'sku_barcode': cleanSku.isEmpty ? null : cleanSku,
      'selling_price': double.parse(item.sellingPrice.toStringAsFixed(2)),
      'cost_price': item.costPrice != null
          ? double.parse(item.costPrice!.toStringAsFixed(2))
          : null,
      'tax_rate': useExplicitTaxRate ? (taxRateOverride ?? item.taxRate) : null,
      'selling_price_includes_tax': item.sellingPriceIncludesTax,
      'cost_price_includes_tax': item.costPriceIncludesTax,
      'stock_quantity': item.stockQuantity,
      'color_value': item.colorValue,
      'is_active': item.isActive,
    };

    try {
      final uri = _buildUri('/items/store', businessId: businessId);
      final res = await http
          .post(
            uri,
            headers: _authHeaders(accessToken, jsonBody: true),
            body: jsonEncode(payload),
          )
          .timeout(_timeout);

      debugPrint('[POS-ITEM] POST $uri -> ${res.statusCode} body=${res.body}');
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final dataMap = _extractObject(decoded);
      return _parseItem(
        dataMap,
        fallbackBusinessId: businessId,
        fallback: item,
      );
    } on PosApiException {
      rethrow;
    } on SocketException catch (e) {
      throw PosApiException(
        message: 'Could not reach server (${e.message}). Check your internet connection.',
        isNetworkError: true,
      );
    } on TimeoutException {
      throw const PosApiException(
        message: 'Server request timed out. Please try again.',
        isNetworkError: true,
      );
    } catch (e) {
      throw PosApiException(message: 'Failed to create item: $e');
    }
  }

  /// `PUT https://test.tokyotoro.uk/api/v1/items/{id}?business_id=<id>`
  Future<PosItem> updateItem({
    required String accessToken,
    required int businessId,
    required PosItem item,
    double? taxRateOverride,
    bool useExplicitTaxRate = true,
  }) async {
    if (item.id == null) {
      throw const PosApiException(message: 'Item ID is missing for update.');
    }

    final cleanSku = item.skuBarcode.trim();
    final payload = <String, dynamic>{
      'business_id': businessId,
      'category_id': item.categoryId,
      'name': item.name.trim(),
      'sku_barcode': cleanSku.isEmpty ? null : cleanSku,
      'selling_price': double.parse(item.sellingPrice.toStringAsFixed(2)),
      'cost_price': item.costPrice != null
          ? double.parse(item.costPrice!.toStringAsFixed(2))
          : null,
      'tax_rate': useExplicitTaxRate ? (taxRateOverride ?? item.taxRate) : null,
      'selling_price_includes_tax': item.sellingPriceIncludesTax,
      'cost_price_includes_tax': item.costPriceIncludesTax,
      'stock_quantity': item.stockQuantity,
      'color_value': item.colorValue,
      'is_active': item.isActive,
    };

    try {
      final uri = _buildUri('/items/${item.id}', businessId: businessId);
      final res = await http
          .put(
            uri,
            headers: _authHeaders(accessToken, jsonBody: true),
            body: jsonEncode(payload),
          )
          .timeout(_timeout);

      debugPrint('[POS-ITEM] PUT $uri -> ${res.statusCode} body=${res.body}');
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final dataMap = _extractObject(decoded);
      return _parseItem(
        dataMap,
        fallbackBusinessId: businessId,
        fallback: item,
      );
    } on PosApiException {
      rethrow;
    } on SocketException catch (e) {
      throw PosApiException(
        message: 'Could not reach server (${e.message}). Check your internet connection.',
        isNetworkError: true,
      );
    } on TimeoutException {
      throw const PosApiException(
        message: 'Server request timed out. Please try again.',
        isNetworkError: true,
      );
    } catch (e) {
      throw PosApiException(message: 'Failed to update item: $e');
    }
  }

  /// `DELETE https://test.tokyotoro.uk/api/v1/items/{id}?business_id=<id>`
  Future<DeleteOutcome> deleteItem({
    required String accessToken,
    required int businessId,
    required int itemId,
  }) async {
    try {
      final uri = _buildUri('/items/$itemId', businessId: businessId);
      final res = await http
          .delete(uri, headers: _authHeaders(accessToken))
          .timeout(_timeout);

      debugPrint('[POS-ITEM] DELETE $uri -> ${res.statusCode} body=${res.body}');
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final dataMap = _extractObject(decoded);
      final hardDeleted = _asBool(dataMap['hard_deleted']) ?? true;
      final topMsg = decoded is Map<String, dynamic>
          ? decoded['message']?.toString()
          : null;
      final dataMsg = dataMap['message']?.toString();
      final msg = (dataMsg != null && dataMsg.trim().isNotEmpty)
          ? dataMsg.trim()
          : ((topMsg != null && topMsg.trim().isNotEmpty)
              ? topMsg.trim()
              : (hardDeleted
                  ? 'Item deleted.'
                  : 'Item deactivated to preserve order history.'));

      return DeleteOutcome(hardDeleted: hardDeleted, message: msg);
    } on PosApiException {
      rethrow;
    } on SocketException catch (e) {
      throw PosApiException(
        message: 'Could not reach server (${e.message}). Check your internet connection.',
        isNetworkError: true,
      );
    } on TimeoutException {
      throw const PosApiException(
        message: 'Server request timed out. Please try again.',
        isNetworkError: true,
      );
    } catch (e) {
      throw PosApiException(message: 'Failed to delete item: $e');
    }
  }

  /// `POST https://test.tokyotoro.uk/api/v1/items/{id}/image?business_id=<id>`
  /// Uploads/replaces the item photo using `multipart/form-data` with key `file`.
  /// Returns the normalized remote `image_url` (or `null` if not present).
  Future<String?> uploadItemImage({
    required String accessToken,
    required int businessId,
    required int itemId,
    required String localFilePath,
  }) async {
    try {
      final uri = _buildUri('/items/$itemId/image', businessId: businessId);
      final req = http.MultipartRequest('POST', uri)
        ..headers.addAll({
          'Authorization': 'Bearer $accessToken',
          'Accept': 'application/json',
        })
        ..fields['business_id'] = businessId.toString()
        ..files.add(await http.MultipartFile.fromPath('file', localFilePath));

      final streamed = await req.send().timeout(const Duration(seconds: 40));
      final res = await http.Response.fromStream(streamed);

      debugPrint('[POS-ITEM] POST $uri (image) -> ${res.statusCode} body=${res.body}');
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final dataMap = _extractObject(decoded);
      return _normalizeImageUrl(
        dataMap['image_url']?.toString() ?? dataMap['image_path']?.toString(),
      );
    } on PosApiException {
      rethrow;
    } on SocketException catch (e) {
      throw PosApiException(
        message: 'Could not upload image (${e.message}). Check your internet connection.',
        isNetworkError: true,
      );
    } on TimeoutException {
      throw const PosApiException(
        message: 'Image upload timed out. Please try again.',
        isNetworkError: true,
      );
    } catch (e) {
      throw PosApiException(message: 'Failed to upload item image: $e');
    }
  }

  /// `DELETE https://test.tokyotoro.uk/api/v1/items/{id}/image?business_id=<id>`
  Future<void> deleteItemImage({
    required String accessToken,
    required int businessId,
    required int itemId,
  }) async {
    try {
      final uri = _buildUri('/items/$itemId/image', businessId: businessId);
      final res = await http
          .delete(uri, headers: _authHeaders(accessToken))
          .timeout(_timeout);

      debugPrint('[POS-ITEM] DELETE $uri (image) -> ${res.statusCode} body=${res.body}');
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }
    } on PosApiException {
      rethrow;
    } on SocketException catch (e) {
      throw PosApiException(
        message: 'Could not remove image (${e.message}).',
        isNetworkError: true,
      );
    } on TimeoutException {
      throw const PosApiException(
        message: 'Image removal timed out.',
        isNetworkError: true,
      );
    } catch (e) {
      throw PosApiException(message: 'Failed to remove item image: $e');
    }
  }

  dynamic _decodeBody(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return {'message': raw};
    }
  }

  bool _isSuccess(dynamic decoded) {
    if (decoded is Map<String, dynamic> && decoded.containsKey('success')) {
      return decoded['success'] == true;
    }
    return true;
  }

  List<dynamic> _extractList(dynamic decoded) {
    if (decoded is List) return decoded;
    if (decoded is Map<String, dynamic>) {
      final data = decoded['data'];
      if (data is List) return data;
      if (data is Map<String, dynamic>) {
        if (data['items'] is List) return data['items'] as List;
        if (data['data'] is List) return data['data'] as List;
      }
      if (decoded['items'] is List) return decoded['items'] as List;
    }
    return const [];
  }

  Map<String, dynamic> _extractObject(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      final data = decoded['data'];
      if (data is Map<String, dynamic>) {
        final inner = data['item'];
        if (inner is Map<String, dynamic>) return inner;
        return data;
      }
      final item = decoded['item'];
      if (item is Map<String, dynamic>) return item;
      return decoded;
    }
    return <String, dynamic>{};
  }

  PosApiException _buildException(int statusCode, dynamic decoded) {
    String? code;
    String message = 'Request failed (HTTP $statusCode).';

    if (decoded is Map<String, dynamic>) {
      code = decoded['code']?.toString();
      final errObj = decoded['error'];
      if (errObj is Map<String, dynamic>) {
        code ??= errObj['code']?.toString();
        final errMsg = errObj['message']?.toString();
        if (errMsg != null && errMsg.trim().isNotEmpty) {
          message = errMsg.trim();
        }
        final fields = errObj['fields'];
        if (fields is Map && fields.isNotEmpty) {
          final firstVal = fields.values.first;
          final detail = firstVal is List && firstVal.isNotEmpty
              ? firstVal.first.toString()
              : firstVal.toString();
          if (detail.trim().isNotEmpty && !message.contains(detail)) {
            message = '$message ($detail)';
          }
        }
      } else {
        final topMsg = decoded['message']?.toString();
        if (topMsg != null && topMsg.trim().isNotEmpty) {
          message = topMsg.trim();
        }
        final errors = decoded['errors'];
        if (errors is Map && errors.isNotEmpty) {
          final firstVal = errors.values.first;
          final detail = firstVal is List && firstVal.isNotEmpty
              ? firstVal.first.toString()
              : firstVal.toString();
          if (detail.trim().isNotEmpty) {
            message = detail.trim();
          }
        }
      }
    }

    return PosApiException(
      statusCode: statusCode,
      code: code,
      message: message,
    );
  }

  String? _normalizeImageUrl(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      final parsed = Uri.tryParse(trimmed);
      if (parsed != null &&
          (parsed.host == 'localhost' || parsed.host == '127.0.0.1')) {
        final origin = Uri.parse(hostOrigin);
        return parsed
            .replace(
              scheme: origin.scheme,
              host: origin.host,
              port: origin.hasPort ? origin.port : null,
            )
            .toString();
      }
      return trimmed;
    }
    if (trimmed.startsWith('/')) {
      return '$hostOrigin$trimmed';
    }
    return '$hostOrigin/$trimmed';
  }

  PosItem _parseItem(
    Map<String, dynamic> map, {
    required int fallbackBusinessId,
    PosItem? fallback,
  }) {
    final rawImg = map.containsKey('image_url')
        ? map['image_url']?.toString()
        : (map.containsKey('image_path')
            ? map['image_path']?.toString()
            : fallback?.imagePath);
    final resolvedImg = (rawImg != null &&
            (rawImg.startsWith('http://') ||
                rawImg.startsWith('https://') ||
                rawImg.startsWith('/storage') ||
                rawImg.startsWith('storage/')))
        ? _normalizeImageUrl(rawImg)
        : (rawImg != null && rawImg.trim().isNotEmpty ? rawImg.trim() : null);

    return PosItem(
      id: _asInt(map['id']) ?? fallback?.id,
      businessId: _asInt(map['business_id']) ?? fallbackBusinessId,
      categoryId: _asInt(map['category_id']) ?? fallback?.categoryId ?? 0,
      name: (map['name']?.toString().trim().isNotEmpty == true)
          ? map['name'].toString().trim()
          : (fallback?.name ?? ''),
      skuBarcode: map.containsKey('sku_barcode')
          ? (map['sku_barcode']?.toString().trim() ?? '')
          : (fallback?.skuBarcode ?? ''),
      sellingPrice:
          _asDouble(map['selling_price']) ?? fallback?.sellingPrice ?? 0.0,
      costPrice: map.containsKey('cost_price')
          ? _asDouble(map['cost_price'])
          : fallback?.costPrice,
      taxRate: _asDouble(map['tax_rate']) ?? fallback?.taxRate ?? 0.0,
      sellingPriceIncludesTax: _asBool(map['selling_price_includes_tax']) ??
          fallback?.sellingPriceIncludesTax ??
          false,
      costPriceIncludesTax: _asBool(map['cost_price_includes_tax']) ??
          fallback?.costPriceIncludesTax ??
          false,
      stockQuantity: map.containsKey('stock_quantity')
          ? _asInt(map['stock_quantity'])
          : fallback?.stockQuantity,
      imagePath: resolvedImg,
      colorValue:
          _asInt(map['color_value']) ?? fallback?.colorValue ?? 0xFF1A2B5F,
      isActive: _asBool(map['is_active']) ?? fallback?.isActive ?? true,
      createdAt:
          _asDateTime(map['created_at']) ?? fallback?.createdAt ?? DateTime.now(),
    );
  }

  int? _asInt(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString().trim());
  }

  double? _asDouble(dynamic v) {
    if (v == null) return null;
    if (v is double) return v;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString().trim());
  }

  bool? _asBool(dynamic v) {
    if (v == null) return null;
    if (v is bool) return v;
    if (v is num) return v != 0;
    final s = v.toString().trim().toLowerCase();
    if (s == 'true' || s == '1') return true;
    if (s == 'false' || s == '0') return false;
    return null;
  }

  DateTime? _asDateTime(dynamic v) {
    if (v == null) return null;
    return DateTime.tryParse(v.toString());
  }
}
