import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../shared/models/models.dart';
import '../storage/pos_repository.dart';
import 'pos_auth_api_service.dart';

/// REST API client for Simple POS Categories endpoints:
/// - `GET    /api/v1/categories`       (optional `active_only`, `is_active`, always `business_id`)
/// - `POST   /api/v1/categories/store` (always includes `business_id`)
/// - `GET    /api/v1/categories/{id}`  (always includes `business_id`)
/// - `PUT    /api/v1/categories/{id}`  (always includes `business_id`)
/// - `DELETE /api/v1/categories/{id}`  (always includes `business_id`)
class PosCategoryApiService {
  static const String baseUrl = PosAuthApiService.baseUrl;
  static const Duration _timeout = Duration(seconds: 20);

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

  /// `GET https://test.tokyotoro.uk/api/v1/categories?business_id=<id>`
  /// Supports optional `active_only` (`true` | `false`) and `is_active` (`true` | `false`).
  Future<List<CategoryModel>> listCategories({
    required String accessToken,
    required int businessId,
    bool? activeOnly,
    bool? isActive,
  }) async {
    final extra = <String, String>{
      if (activeOnly != null) 'active_only': activeOnly.toString(),
      if (isActive != null) 'is_active': isActive.toString(),
    };
    try {
      final uri = _buildUri('/categories', businessId: businessId, extraQuery: extra);
      final res = await http
          .get(
            uri,
            headers: _authHeaders(accessToken),
          )
          .timeout(_timeout);

      debugPrint('[POS-CAT] GET $uri -> ${res.statusCode}');
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final rawList = _extractList(decoded);
      final categories = rawList
          .whereType<Map<String, dynamic>>()
          .map((m) => _parseCategory(m, fallbackBusinessId: businessId))
          .toList();
      categories.sort((a, b) {
        final cmp = a.sortOrder.compareTo(b.sortOrder);
        if (cmp != 0) return cmp;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      return categories;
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
      throw PosApiException(message: 'Failed to load categories: $e');
    }
  }

  /// `GET https://test.tokyotoro.uk/api/v1/categories/{id}?business_id=<id>`
  Future<CategoryModel> getCategory({
    required String accessToken,
    required int businessId,
    required int categoryId,
  }) async {
    try {
      final res = await http
          .get(
            _buildUri('/categories/$categoryId', businessId: businessId),
            headers: _authHeaders(accessToken),
          )
          .timeout(_timeout);

      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final dataMap = _extractObject(decoded);
      return _parseCategory(dataMap, fallbackBusinessId: businessId);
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
      throw PosApiException(message: 'Failed to load category: $e');
    }
  }

  /// `POST https://test.tokyotoro.uk/api/v1/categories/store?business_id=<id>`
  Future<CategoryModel> createCategory({
    required String accessToken,
    required int businessId,
    required CategoryModel category,
  }) async {
    final payload = <String, dynamic>{
      'business_id': businessId,
      'name': category.name.trim(),
      'description': category.description.trim(),
      'color_value': category.colorValue,
      'icon_name': category.iconName,
      'sort_order': category.sortOrder,
      'is_active': category.isActive,
    };

    try {
      final uri = _buildUri('/categories/store', businessId: businessId);
      final res = await http
          .post(
            uri,
            headers: _authHeaders(accessToken, jsonBody: true),
            body: jsonEncode(payload),
          )
          .timeout(_timeout);

      debugPrint('[POS-CAT] POST $uri -> ${res.statusCode} body=${res.body}');
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final dataMap = _extractObject(decoded);
      return _parseCategory(
        dataMap,
        fallbackBusinessId: businessId,
        fallback: category,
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
      throw PosApiException(message: 'Failed to create category: $e');
    }
  }

  /// `PUT https://test.tokyotoro.uk/api/v1/categories/{id}?business_id=<id>`
  Future<CategoryModel> updateCategory({
    required String accessToken,
    required int businessId,
    required CategoryModel category,
  }) async {
    if (category.id == null) {
      throw const PosApiException(message: 'Category ID is missing for update.');
    }

    final payload = <String, dynamic>{
      'business_id': businessId,
      'name': category.name.trim(),
      'description': category.description.trim(),
      'color_value': category.colorValue,
      'icon_name': category.iconName,
      'sort_order': category.sortOrder,
      'is_active': category.isActive,
    };

    try {
      final uri = _buildUri('/categories/${category.id}', businessId: businessId);
      final res = await http
          .put(
            uri,
            headers: _authHeaders(accessToken, jsonBody: true),
            body: jsonEncode(payload),
          )
          .timeout(_timeout);

      debugPrint('[POS-CAT] PUT $uri -> ${res.statusCode} body=${res.body}');
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final dataMap = _extractObject(decoded);
      return _parseCategory(
        dataMap,
        fallbackBusinessId: businessId,
        fallback: category,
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
      throw PosApiException(message: 'Failed to update category: $e');
    }
  }

  /// `DELETE https://test.tokyotoro.uk/api/v1/categories/{id}?business_id=<id>`
  Future<DeleteOutcome> deleteCategory({
    required String accessToken,
    required int businessId,
    required int categoryId,
  }) async {
    try {
      final uri = _buildUri('/categories/$categoryId', businessId: businessId);
      final res = await http
          .delete(
            uri,
            headers: _authHeaders(accessToken),
          )
          .timeout(_timeout);

      debugPrint('[POS-CAT] DELETE $uri -> ${res.statusCode} body=${res.body}');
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
                  ? 'Category deleted.'
                  : 'Category deactivated to preserve history.'));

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
      throw PosApiException(message: 'Failed to delete category: $e');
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
        if (data['categories'] is List) return data['categories'] as List;
        if (data['data'] is List) return data['data'] as List;
      }
      if (decoded['categories'] is List) return decoded['categories'] as List;
    }
    return const [];
  }

  Map<String, dynamic> _extractObject(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      final data = decoded['data'];
      if (data is Map<String, dynamic>) {
        final inner = data['category'];
        if (inner is Map<String, dynamic>) return inner;
        return data;
      }
      final cat = decoded['category'];
      if (cat is Map<String, dynamic>) return cat;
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

  CategoryModel _parseCategory(
    Map<String, dynamic> map, {
    required int fallbackBusinessId,
    CategoryModel? fallback,
  }) {
    return CategoryModel(
      id: _asInt(map['id']) ?? fallback?.id,
      businessId: _asInt(map['business_id']) ?? fallbackBusinessId,
      name: (map['name']?.toString().trim().isNotEmpty == true)
          ? map['name'].toString().trim()
          : (fallback?.name ?? ''),
      description: map['description']?.toString() ?? fallback?.description ?? '',
      colorValue:
          _asInt(map['color_value']) ?? fallback?.colorValue ?? 0xFF2341A8,
      iconName: (map['icon_name']?.toString().trim().isNotEmpty == true)
          ? map['icon_name'].toString().trim()
          : (fallback?.iconName ?? 'category'),
      sortOrder: _asInt(map['sort_order']) ?? fallback?.sortOrder ?? 0,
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
