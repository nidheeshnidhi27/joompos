import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../shared/models/models.dart';
import 'pos_auth_api_service.dart';

/// REST API client for Simple POS Orders endpoints:
/// - `POST  /api/v1/orders/store?business_id=<id>` (cash checkout / create order)
/// - `GET   /api/v1/orders?business_id=<id>&...` (list orders / sales history)
/// - `GET   /api/v1/orders/{id}?business_id=<id>` (single order / receipt detail)
/// - `PATCH /api/v1/orders/{id}/kot-printed?business_id=<id>` (mark KOT printed)
class PosOrderApiService {
  static const String baseUrl = PosAuthApiService.baseUrl;
  static const Duration _timeout = Duration(seconds: 25);

  Uri _buildUri(
    String path, {
    required int businessId,
    Map<String, String>? queryParams,
  }) {
    final params = <String, String>{
      'business_id': businessId.toString(),
      ...?queryParams,
    };
    return Uri.parse('$baseUrl$path').replace(queryParameters: params);
  }

  Map<String, String> _authHeaders(
    String accessToken, {
    bool jsonBody = false,
    String? idempotencyKey,
  }) =>
      {
        'Authorization': 'Bearer $accessToken',
        'Accept': 'application/json',
        if (jsonBody) 'Content-Type': 'application/json',
        if (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
          'Idempotency-Key': idempotencyKey.trim(),
      };

  /// `POST https://test.tokyotoro.uk/api/v1/orders/store?business_id=<id>`
  /// Returns `201 Created` on new order or `200 OK` on idempotent retry.
  /// Throws [PosApiException] on `409 IDEMPOTENCY_CONFLICT`, `422 INSUFFICIENT_STOCK`, etc.
  Future<OrderRecord> createOrder({
    required String accessToken,
    required int businessId,
    required String clientUuid,
    required String idempotencyKey,
    required List<CartLine> cartLines,
    required String paymentMethod,
    required double amountTendered,
    String tableNumber = '',
    String notes = '',
    bool kotPrinted = false,
    bool includeOrderDiscount = false,
    DiscountType? orderDiscountType,
    double orderDiscountValue = 0.0,
    double tipAmount = 0.0,
    String? fallbackCashierName,
    int? fallbackCashierId,
  }) async {
    final itemsPayload = cartLines
        .where((line) => line.item.id != null)
        .map((line) {
          final hasDisc = line.discountValue > 0;
          return <String, dynamic>{
            'item_id': line.item.id!,
            'quantity': line.quantity,
            if (hasDisc) 'discount_type': line.discountType.value,
            if (hasDisc)
              'discount_value':
                  double.parse(line.discountValue.toStringAsFixed(2)),
            if (line.specialInstructions.trim().isNotEmpty)
              'notes': line.specialInstructions.trim(),
          };
        })
        .toList();

    final payload = <String, dynamic>{
      'business_id': businessId,
      'client_uuid': clientUuid,
      'idempotency_key': idempotencyKey,
      if (tableNumber.trim().isNotEmpty) 'table_number': tableNumber.trim(),
      if (notes.trim().isNotEmpty) 'notes': notes.trim(),
      'kot_printed': kotPrinted,
      if (includeOrderDiscount)
        'order_discount_type': orderDiscountType?.value,
      if (includeOrderDiscount)
        'order_discount_value':
            double.parse(orderDiscountValue.toStringAsFixed(2)),
      'tip_amount': double.parse(tipAmount.toStringAsFixed(2)),
      'payment_method': paymentMethod,
      'amount_tendered': double.parse(amountTendered.toStringAsFixed(2)),
      'items': itemsPayload,
    };

    try {
      final uri = _buildUri('/orders/store', businessId: businessId);
      final res = await http
          .post(
            uri,
            headers: _authHeaders(
              accessToken,
              jsonBody: true,
              idempotencyKey: idempotencyKey,
            ),
            body: jsonEncode(payload),
          )
          .timeout(_timeout);

      debugPrint('[POS-ORDER] POST $uri -> ${res.statusCode} body=${res.body}');
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final obj = _extractOrderMap(decoded);
      return _parseOrder(
        obj,
        fallbackBusinessId: businessId,
        fallbackClientUuid: clientUuid,
        fallbackIdempotencyKey: idempotencyKey,
        fallbackCashierId: fallbackCashierId,
        fallbackCashierName: fallbackCashierName,
        fallbackAmountTendered: amountTendered,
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
      throw PosApiException(message: 'Failed to create order: $e');
    }
  }

  /// `GET https://test.tokyotoro.uk/api/v1/orders?business_id=<id>&...`
  Future<List<OrderRecord>> listOrders({
    required String accessToken,
    required int businessId,
    DateTime? startDate,
    DateTime? endDate,
    String? status,
    PaymentMethodType? paymentMethod,
    String? search,
    int page = 1,
    int limit = 50,
  }) async {
    final query = <String, String>{
      if (startDate != null)
        'start_date': _formatUtcIso(startDate),
      if (endDate != null)
        'end_date': _formatUtcIso(endDate),
      if (status != null && status.isNotEmpty && status != 'all')
        'status': status,
      if (paymentMethod != null)
        'payment_method': paymentMethod.value,
      if (search != null && search.trim().isNotEmpty)
        'search': search.trim(),
      'page': page.toString(),
      'limit': limit.clamp(1, 100).toString(),
    };

    try {
      final uri = _buildUri('/orders', businessId: businessId, queryParams: query);
      final res = await http
          .get(uri, headers: _authHeaders(accessToken))
          .timeout(_timeout);

      debugPrint(
        '[POS-ORDER] GET $uri -> ${res.statusCode}${res.statusCode >= 400 ? ' body=${res.body}' : ''}',
      );
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final rawList = _extractList(decoded);
      return rawList
          .whereType<Map<String, dynamic>>()
          .map((m) => _parseOrder(m, fallbackBusinessId: businessId))
          .toList();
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
      throw PosApiException(message: 'Failed to load sales history: $e');
    }
  }

  /// `GET https://test.tokyotoro.uk/api/v1/orders/{id}?business_id=<id>`
  Future<OrderRecord> getOrder({
    required String accessToken,
    required int businessId,
    required int orderId,
  }) async {
    try {
      final uri = _buildUri('/orders/$orderId', businessId: businessId);
      final res = await http
          .get(uri, headers: _authHeaders(accessToken))
          .timeout(_timeout);

      debugPrint(
        '[POS-ORDER] GET $uri -> ${res.statusCode}${res.statusCode >= 400 ? ' body=${res.body}' : ''}',
      );
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final obj = _extractOrderMap(decoded);
      return _parseOrder(obj, fallbackBusinessId: businessId);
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
      throw PosApiException(message: 'Failed to load order details: $e');
    }
  }

  /// `PATCH https://test.tokyotoro.uk/api/v1/orders/{id}/kot-printed?business_id=<id>`
  Future<OrderRecord?> markKotPrinted({
    required String accessToken,
    required int businessId,
    required int orderId,
  }) async {
    try {
      final uri =
          _buildUri('/orders/$orderId/kot-printed', businessId: businessId);
      final res = await http
          .patch(
            uri,
            headers: _authHeaders(accessToken, jsonBody: true),
            body: jsonEncode({'business_id': businessId}),
          )
          .timeout(_timeout);

      debugPrint('[POS-ORDER] PATCH $uri -> ${res.statusCode} body=${res.body}');
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final obj = _extractOrderMap(decoded);
      if (obj.isNotEmpty && (obj.containsKey('id') || obj.containsKey('order_number'))) {
        return _parseOrder(obj, fallbackBusinessId: businessId);
      }
      return null;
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
      throw PosApiException(message: 'Failed to mark KOT printed: $e');
    }
  }

  String _formatUtcIso(DateTime dt) {
    final utc = dt.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${utc.year.toString().padLeft(4, '0')}-${two(utc.month)}-${two(utc.day)}'
        'T${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)}Z';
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
        final orders = data['orders'] ?? data['items'] ?? data['data'];
        if (orders is List) return orders;
      }
      final top = decoded['orders'];
      if (top is List) return top;
    }
    return const [];
  }

  Map<String, dynamic> _extractOrderMap(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      final data = decoded['data'];
      if (data is Map<String, dynamic>) {
        final inner = data['order'];
        if (inner is Map<String, dynamic>) return inner;
        return data;
      }
      final order = decoded['order'];
      if (order is Map<String, dynamic>) return order;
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

  OrderRecord _parseOrder(
    Map<String, dynamic> map, {
    required int fallbackBusinessId,
    String? fallbackClientUuid,
    String? fallbackIdempotencyKey,
    int? fallbackCashierId,
    String? fallbackCashierName,
    double? fallbackAmountTendered,
  }) {
    final orderId = _asInt(map['id']);
    final businessId = _asInt(map['business_id']) ?? fallbackBusinessId;
    final createdAt = _asDateTime(map['created_at']) ?? DateTime.now();

    final orderNumber = map['order_number']?.toString().trim().isNotEmpty == true
        ? map['order_number'].toString().trim()
        : (orderId != null ? 'ORD-${orderId.toString().padLeft(4, '0')}' : 'ORD-0000');
    final receiptNumber =
        map['receipt_number']?.toString().trim().isNotEmpty == true
            ? map['receipt_number'].toString().trim()
            : orderNumber.replaceFirst('ORD-', 'RCP-');

    final clientUuid =
        map['client_uuid']?.toString().trim().isNotEmpty == true
            ? map['client_uuid'].toString().trim()
            : (fallbackClientUuid ?? 'remote-${orderId ?? createdAt.millisecondsSinceEpoch}');

    final paymentMethodStr =
        map['payment_method']?.toString().trim().toLowerCase() ?? 'cash';
    final paymentMethod = PaymentMethodType.fromString(paymentMethodStr);

    final subtotal = _asDouble(map['subtotal']) ?? 0.0;
    final discountTotal = _asDouble(map['discount_total']) ??
        ((_asDouble(map['item_discount_total']) ?? 0.0) +
            (_asDouble(map['order_discount_amount']) ?? 0.0));
    final taxTotal = _asDouble(map['tax_total']) ?? 0.0;
    final tipAmount = _asDouble(map['tip_amount']) ?? 0.0;
    final grandTotal = _asDouble(map['grand_total']) ??
        (subtotal - discountTotal + taxTotal + tipAmount);

    // Parse order items
    final rawItems = map['items'] ?? map['order_items'];
    final items = <OrderItemRecord>[];
    if (rawItems is List) {
      for (final entry in rawItems) {
        if (entry is Map<String, dynamic>) {
          items.add(_parseOrderItem(entry, fallbackOrderId: orderId));
        }
      }
    }

    // Parse payment & allocations (handles single `payment`, `payments` list, or flat fields)
    PaymentRecord? payment;
    Map<String, dynamic>? paymentMap;
    if (map['payment'] is Map<String, dynamic>) {
      paymentMap = map['payment'] as Map<String, dynamic>;
    } else if (map['payments'] is List && (map['payments'] as List).isNotEmpty) {
      final first = (map['payments'] as List).first;
      if (first is Map<String, dynamic>) paymentMap = first;
    }

    if (paymentMap != null) {
      payment = _parsePayment(
        paymentMap,
        fallbackOrderId: orderId,
        fallbackBusinessId: businessId,
        fallbackMethod: paymentMethod,
        fallbackTotal: grandTotal,
        fallbackIdempotencyKey: fallbackIdempotencyKey ?? clientUuid,
        fallbackCreatedAt: createdAt,
      );
    } else if (map.containsKey('amount_tendered') ||
        map.containsKey('change_due') ||
        fallbackAmountTendered != null) {
      final tendered =
          _asDouble(map['amount_tendered']) ?? fallbackAmountTendered ?? grandTotal;
      final changeDue = _asDouble(map['change_due']) ??
          (tendered - grandTotal).clamp(0.0, double.infinity);
      final idempKey =
          map['idempotency_key']?.toString().trim().isNotEmpty == true
              ? map['idempotency_key'].toString().trim()
              : (fallbackIdempotencyKey ?? clientUuid);
      payment = PaymentRecord(
        orderId: orderId,
        businessId: businessId,
        transactionRef: map['transaction_ref']?.toString() ??
            'TXN-${orderId ?? createdAt.millisecondsSinceEpoch}',
        idempotencyKey: idempKey,
        paymentMethod: paymentMethod,
        totalAmount: grandTotal,
        amountTendered: tendered,
        changeDue: changeDue,
        status: map['payment_status']?.toString() ?? 'verified',
        providerRef: map['provider_ref']?.toString(),
        createdAt: createdAt,
        allocations: [
          PaymentAllocation(
            orderId: orderId,
            tenderType: paymentMethod.value,
            amount: grandTotal,
            status: 'verified',
            createdAt: createdAt,
          ),
        ],
      );
    }

    final cashierMap = map['cashier'] is Map<String, dynamic>
        ? map['cashier'] as Map<String, dynamic>
        : null;
    final cashierName =
        (map['cashier_name']?.toString().trim().isNotEmpty == true)
            ? map['cashier_name'].toString().trim()
            : (cashierMap?['name']?.toString().trim().isNotEmpty == true
                ? cashierMap!['name'].toString().trim()
                : (fallbackCashierName ?? 'Staff'));

    return OrderRecord(
      id: orderId,
      clientUuid: clientUuid,
      businessId: businessId,
      orderNumber: orderNumber,
      receiptNumber: receiptNumber,
      cashierId: _asInt(map['cashier_id']) ??
          _asInt(cashierMap?['id']) ??
          fallbackCashierId,
      cashierName: cashierName,
      tableNumber: map['table_number']?.toString() ?? '',
      subtotal: subtotal,
      discountTotal: discountTotal,
      taxTotal: taxTotal,
      tipAmount: tipAmount,
      grandTotal: grandTotal,
      paymentMethod: paymentMethod,
      paymentStatus: map['payment_status']?.toString() ?? 'paid',
      orderStatus: (map['order_status'] ?? map['status'])?.toString() ?? 'completed',
      kotPrinted: _asBool(map['kot_printed']) ?? false,
      syncStatus: map['sync_status']?.toString() ?? 'synced',
      notes: map['notes']?.toString() ?? '',
      createdAt: createdAt,
      items: items,
      payment: payment,
    );
  }

  OrderItemRecord _parseOrderItem(
    Map<String, dynamic> map, {
    int? fallbackOrderId,
  }) {
    final qty = _asInt(map['quantity']) ?? 1;
    final unitPrice = _asDouble(map['unit_price_snapshot']) ??
        _asDouble(map['unit_price']) ??
        _asDouble(map['selling_price']) ??
        0.0;
    final disc = _asDouble(map['item_discount']) ??
        _asDouble(map['discount_amount']) ??
        0.0;
    final lineTax = _asDouble(map['line_tax']) ?? _asDouble(map['tax_amount']) ?? 0.0;
    final lineTotal = _asDouble(map['line_total']) ??
        ((unitPrice * qty) - disc + lineTax);

    return OrderItemRecord(
      id: _asInt(map['id']),
      orderId: _asInt(map['order_id']) ?? fallbackOrderId,
      itemId: _asInt(map['item_id']),
      itemNameSnapshot: map['item_name_snapshot']?.toString() ??
          map['item_name']?.toString() ??
          map['name']?.toString() ??
          'Item',
      unitPriceSnapshot: unitPrice,
      taxRateSnapshot: _asDouble(map['tax_rate_snapshot']) ??
          _asDouble(map['tax_rate']) ??
          0.0,
      quantity: qty,
      itemDiscount: disc,
      lineTax: lineTax,
      lineTotal: lineTotal,
      notes: map['notes']?.toString() ?? '',
    );
  }

  PaymentRecord _parsePayment(
    Map<String, dynamic> map, {
    int? fallbackOrderId,
    required int fallbackBusinessId,
    required PaymentMethodType fallbackMethod,
    required double fallbackTotal,
    required String fallbackIdempotencyKey,
    required DateTime fallbackCreatedAt,
  }) {
    final payId = _asInt(map['id']);
    final orderId = _asInt(map['order_id']) ?? fallbackOrderId;
    final method = map['payment_method'] != null
        ? PaymentMethodType.fromString(map['payment_method'].toString())
        : fallbackMethod;
    final total = _asDouble(map['total_amount']) ??
        _asDouble(map['amount']) ??
        fallbackTotal;
    final tendered = _asDouble(map['amount_tendered']) ?? total;
    final changeDue = _asDouble(map['change_due']) ??
        (tendered - total).clamp(0.0, double.infinity);
    final createdAt = _asDateTime(map['created_at']) ?? fallbackCreatedAt;

    final rawAllocs = map['allocations'] ?? map['payment_allocations'];
    final allocs = <PaymentAllocation>[];
    if (rawAllocs is List) {
      for (final a in rawAllocs) {
        if (a is Map<String, dynamic>) {
          allocs.add(PaymentAllocation(
            id: _asInt(a['id']),
            paymentId: _asInt(a['payment_id']) ?? payId,
            orderId: _asInt(a['order_id']) ?? orderId,
            tenderType: a['tender_type']?.toString() ?? method.value,
            amount: _asDouble(a['amount']) ?? total,
            status: a['status']?.toString() ?? 'verified',
            providerRef: a['provider_ref']?.toString(),
            createdAt: _asDateTime(a['created_at']) ?? createdAt,
          ));
        }
      }
    }

    return PaymentRecord(
      id: payId,
      orderId: orderId,
      businessId: _asInt(map['business_id']) ?? fallbackBusinessId,
      transactionRef: map['transaction_ref']?.toString() ??
          'TXN-${payId ?? orderId ?? createdAt.millisecondsSinceEpoch}',
      idempotencyKey: map['idempotency_key']?.toString() ?? fallbackIdempotencyKey,
      paymentMethod: method,
      totalAmount: total,
      amountTendered: tendered,
      changeDue: changeDue,
      status: map['status']?.toString() ?? 'verified',
      providerRef: map['provider_ref']?.toString(),
      createdAt: createdAt,
      allocations: allocs,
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
