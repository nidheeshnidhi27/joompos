import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../shared/models/models.dart';
import 'pos_auth_api_service.dart';

class DashboardDayBreakdown {
  final String date;
  final double totalSales;
  final int totalOrders;
  final double cashAmount;
  final double cardAmount;

  const DashboardDayBreakdown({
    required this.date,
    required this.totalSales,
    required this.totalOrders,
    required this.cashAmount,
    required this.cardAmount,
  });
}

class DashboardData {
  final ReportSummary summary;
  final double totalSales;
  final double averageOrderValue;
  final double tipsTotal;
  final String? currencyCode;
  final String? currencySymbol;
  final String? startDate;
  final String? endDate;
  final int? activeItemsCount;
  final int? activeCategoriesCount;
  final int? lowStockCount;
  final List<DashboardDayBreakdown> dailyBreakdown;
  final List<OrderRecord> recentOrders;

  DashboardData({
    required this.summary,
    double? totalSales,
    this.averageOrderValue = 0.0,
    this.tipsTotal = 0.0,
    this.currencyCode,
    this.currencySymbol,
    this.startDate,
    this.endDate,
    this.activeItemsCount,
    this.activeCategoriesCount,
    this.lowStockCount,
    this.dailyBreakdown = const [],
    this.recentOrders = const [],
  }) : totalSales = totalSales ?? summary.netSales;
}

/// REST API client for Simple POS Dashboard endpoint:
/// - `GET /api/v1/dashboard?business_id=<id>`
class PosDashboardApiService {
  static const String baseUrl = PosAuthApiService.baseUrl;
  static const Duration _timeout = Duration(seconds: 20);

  Uri _buildUri(int businessId) => Uri.parse('$baseUrl/dashboard')
      .replace(queryParameters: {'business_id': businessId.toString()});

  Map<String, String> _authHeaders(String accessToken) => {
        'Authorization': 'Bearer $accessToken',
        'Accept': 'application/json',
      };

  /// `GET https://test.tokyotoro.uk/api/v1/dashboard?business_id=<id>`
  Future<DashboardData> getDashboard({
    required String accessToken,
    required int businessId,
  }) async {
    try {
      final uri = _buildUri(businessId);
      final res = await http
          .get(uri, headers: _authHeaders(accessToken))
          .timeout(_timeout);

      debugPrint(
        '[POS-DASH] GET $uri -> ${res.statusCode} body=${res.body}',
      );
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final data = _extractDataMap(decoded);
      return _parseDashboard(data, businessId: businessId);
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
      throw PosApiException(message: 'Failed to load dashboard: $e');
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

  Map<String, dynamic> _extractDataMap(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      final data = decoded['data'];
      if (data is Map<String, dynamic>) return data;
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
      } else {
        final topMsg = decoded['message']?.toString();
        if (topMsg != null && topMsg.trim().isNotEmpty) {
          message = topMsg.trim();
        }
      }
    }

    return PosApiException(
      statusCode: statusCode,
      code: code,
      message: message,
    );
  }

  DashboardData _parseDashboard(
    Map<String, dynamic> root, {
    required int businessId,
  }) {
    // Support flat or nested response blocks (today / summary / sales / payments / counts / kpis / stats)
    final today = _asMap(root['today']) ??
        _asMap(root['summary']) ??
        _asMap(root['daily']) ??
        _asMap(root['stats']) ??
        _asMap(root['kpis']);
    final sales = _asMap(root['sales']) ?? _asMap(today?['sales']);
    final payments = _asMap(root['payments']) ??
        _asMap(root['payment_breakdown']) ??
        _asMap(root['payment_methods']) ??
        _asMap(today?['payments']) ??
        _asMap(today?['payment_breakdown']);
    final counts = _asMap(root['counts']) ?? _asMap(root['catalog']);

    final sources = <Map<String, dynamic>>[
      root,
      if (today != null) today,
      if (sales != null) sales,
      if (payments != null) payments,
      if (counts != null) counts,
    ];

    final totalSales = _pickDouble(sources, const [
          'total_sales',
          'today_sales',
          'today_sale',
          'sales_total',
          'grand_total',
          'revenue',
          'net_sales',
        ]) ??
        0.0;

    final netSales = _pickDouble(sources, const [
          'net_sales',
          'total_sales',
          'today_sales',
          'today_sale',
        ]) ??
        totalSales;

    final grossSales = _pickDouble(sources, const [
          'total_sales',
          'gross_sales',
          'subtotal',
          'today_gross_sales',
          'today_sales',
        ]) ??
        totalSales;

    final totalDiscounts = _pickDouble(sources, const [
          'total_discounts',
          'discount_total',
          'discounts',
          'today_discounts',
        ]) ??
        0.0;

    final taxCollected = _pickDouble(sources, const [
          'total_tax',
          'tax_collected',
          'tax_total',
          'today_tax',
          'tax',
        ]) ??
        0.0;

    final tipsTotal = _pickDouble(sources, const [
          'total_tips',
          'tips_total',
          'tip_total',
          'tips_collected',
          'today_tips',
          'tips',
        ]) ??
        0.0;

    final averageOrderValue = _pickDouble(sources, const [
          'average_order_value',
          'avg_order_value',
          'aov',
        ]) ??
        0.0;

    final transactions = _pickInt(sources, const [
          'total_orders',
          'today_transactions',
          'daily_transactions',
          'transactions_count',
          'transaction_count',
          'transactions',
          'completed_orders',
          'orders_count',
          'order_count',
          'today_orders',
        ]) ??
        0;

    final refundedOrders = _pickInt(sources, const [
          'refunded_orders',
          'refunds_count',
          'refund_count',
          'refunded_count',
        ]) ??
        0;

    final cashTotal = _pickAmount(sources, const [
          'cash_amount',
          'cash_received',
          'cash_total',
          'cash_sales',
          'today_cash',
          'cash',
        ]) ??
        0.0;

    final cardTotal = _pickAmount(sources, const [
          'card_amount',
          'card_received',
          'card_total',
          'card_sales',
          'today_card',
          'card',
        ]) ??
        0.0;

    final splitTotal = _pickAmount(sources, const [
          'split_amount',
          'split_total',
          'split_order_total',
          'split_sales',
          'split',
        ]) ??
        0.0;

    final dailyBreakdown = <DashboardDayBreakdown>[];
    final rawBreakdown = root['daily_breakdown'] ?? today?['daily_breakdown'];
    if (rawBreakdown is List) {
      for (final entry in rawBreakdown) {
        if (entry is Map<String, dynamic>) {
          dailyBreakdown.add(DashboardDayBreakdown(
            date: entry['date']?.toString() ?? '',
            totalSales: _asDouble(entry['total_sales']) ?? 0.0,
            totalOrders: _asInt(entry['total_orders']) ?? 0,
            cashAmount: _asDouble(entry['cash_amount']) ?? 0.0,
            cardAmount: _asDouble(entry['card_amount']) ?? 0.0,
          ));
        }
      }
    }

    final splitCount = _pickInt(sources, const [
          'split_order_count',
          'split_orders',
          'split_count',
        ]) ??
        0;

    final activeItemsCount = _pickInt(sources, const [
      'active_items_count',
      'active_items',
      'items_count',
      'products_count',
    ]);

    final activeCategoriesCount = _pickInt(sources, const [
      'active_categories_count',
      'active_categories',
      'categories_count',
    ]);

    final lowStockCount = _pickInt(sources, const [
      'low_stock_count',
      'low_stock_items_count',
      'low_stock',
    ]);

    // Optional top items
    final topItems = <ItemSalesSummary>[];
    final rawTop = root['top_items'] ?? today?['top_items'];
    if (rawTop is List) {
      for (final entry in rawTop) {
        if (entry is Map<String, dynamic>) {
          topItems.add(ItemSalesSummary(
            itemName: entry['item_name']?.toString() ??
                entry['item_name_snapshot']?.toString() ??
                entry['name']?.toString() ??
                'Item',
            quantitySold: _asInt(entry['quantity_sold'] ?? entry['quantity'] ?? entry['qty']) ?? 0,
            revenue: _asDouble(entry['revenue'] ?? entry['total'] ?? entry['sales']) ?? 0.0,
          ));
        }
      }
    }

    // Optional cashier sales
    final cashierSales = <CashierSalesSummary>[];
    final rawCashiers = root['cashier_sales'] ?? today?['cashier_sales'];
    if (rawCashiers is List) {
      for (final entry in rawCashiers) {
        if (entry is Map<String, dynamic>) {
          cashierSales.add(CashierSalesSummary(
            cashierName: entry['cashier_name']?.toString() ??
                entry['name']?.toString() ??
                'Staff',
            orderCount: _asInt(entry['order_count'] ?? entry['orders_count'] ?? entry['orders']) ?? 0,
            totalSales: _asDouble(entry['total_sales'] ?? entry['sales'] ?? entry['total']) ?? 0.0,
          ));
        }
      }
    }

    // Optional recent orders / daily transactions list
    final recentOrders = <OrderRecord>[];
    final rawRecent = root['recent_orders'] ??
        root['daily_transactions_list'] ??
        root['transactions_list'] ??
        root['orders'] ??
        today?['recent_orders'];
    if (rawRecent is List) {
      for (final entry in rawRecent) {
        if (entry is Map<String, dynamic>) {
          final id = _asInt(entry['id']);
          final createdAt = _asDateTime(entry['created_at']) ?? DateTime.now();
          final orderNum = entry['order_number']?.toString() ??
              (id != null ? 'ORD-${id.toString().padLeft(4, '0')}' : 'ORD');
          final receiptNum = entry['receipt_number']?.toString() ??
              orderNum.replaceFirst('ORD-', 'RCP-');
          recentOrders.add(OrderRecord(
            id: id,
            clientUuid: entry['client_uuid']?.toString() ??
                'dash-${id ?? createdAt.millisecondsSinceEpoch}',
            businessId: _asInt(entry['business_id']) ?? businessId,
            orderNumber: orderNum,
            receiptNumber: receiptNum,
            cashierId: _asInt(entry['cashier_id']),
            cashierName: entry['cashier_name']?.toString() ?? 'Staff',
            tableNumber: entry['table_number']?.toString() ?? '',
            subtotal: _asDouble(entry['subtotal']) ?? 0.0,
            discountTotal: _asDouble(entry['discount_total']) ?? 0.0,
            taxTotal: _asDouble(entry['tax_total']) ?? 0.0,
            tipAmount: _asDouble(entry['tip_amount']) ?? 0.0,
            grandTotal: _asDouble(entry['grand_total'] ?? entry['total']) ?? 0.0,
            paymentMethod: PaymentMethodType.fromString(
              entry['payment_method']?.toString() ?? 'cash',
            ),
            paymentStatus: entry['payment_status']?.toString() ?? 'paid',
            orderStatus:
                (entry['order_status'] ?? entry['status'])?.toString() ??
                    'completed',
            kotPrinted: _asBool(entry['kot_printed']) ?? false,
            syncStatus: 'synced',
            notes: entry['notes']?.toString() ?? '',
            createdAt: createdAt,
          ));
        }
      }
    }

    return DashboardData(
      summary: ReportSummary(
        grossSales: grossSales,
        totalDiscounts: totalDiscounts,
        netSales: netSales,
        taxCollected: taxCollected,
        completedOrders: transactions,
        refundedOrders: refundedOrders,
        cashTotal: cashTotal,
        cardTotal: cardTotal,
        splitOrderTotal: splitTotal,
        splitOrderCount: splitCount,
        topItems: topItems,
        cashierSales: cashierSales,
      ),
      totalSales: totalSales,
      averageOrderValue: averageOrderValue,
      tipsTotal: tipsTotal,
      currencyCode: root['currency_code']?.toString(),
      currencySymbol: root['currency_symbol']?.toString(),
      startDate: root['start_date']?.toString(),
      endDate: root['end_date']?.toString(),
      activeItemsCount: activeItemsCount,
      activeCategoriesCount: activeCategoriesCount,
      lowStockCount: lowStockCount,
      dailyBreakdown: dailyBreakdown,
      recentOrders: recentOrders,
    );
  }

  Map<String, dynamic>? _asMap(dynamic v) =>
      v is Map<String, dynamic> ? v : null;

  double? _pickDouble(List<Map<String, dynamic>> sources, List<String> keys) {
    for (final src in sources) {
      for (final key in keys) {
        if (!src.containsKey(key)) continue;
        final val = _asDouble(src[key]);
        if (val != null) return val;
      }
    }
    return null;
  }

  /// Like [_pickDouble], but also supports nested payment objects like `{"amount": 12.5, "total": 12.5}`.
  double? _pickAmount(List<Map<String, dynamic>> sources, List<String> keys) {
    for (final src in sources) {
      for (final key in keys) {
        if (!src.containsKey(key)) continue;
        final raw = src[key];
        final direct = _asDouble(raw);
        if (direct != null) return direct;
        if (raw is Map<String, dynamic>) {
          final nested = _asDouble(
            raw['total'] ?? raw['amount'] ?? raw['received'] ?? raw['sum'],
          );
          if (nested != null) return nested;
        }
      }
    }
    return null;
  }

  int? _pickInt(List<Map<String, dynamic>> sources, List<String> keys) {
    for (final src in sources) {
      for (final key in keys) {
        if (!src.containsKey(key)) continue;
        final raw = src[key];
        if (raw is List) continue;
        final val = _asInt(raw);
        if (val != null) return val;
      }
    }
    return null;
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
