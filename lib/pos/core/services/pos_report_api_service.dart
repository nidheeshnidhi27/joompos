import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../shared/models/models.dart';
import 'pos_auth_api_service.dart';
import 'pos_dashboard_api_service.dart';

class ReportSummaryResponse {
  final ReportSummary summary;
  final double totalSales;
  final double tipsTotal;
  final double averageOrderValue;
  final String? currencyCode;
  final String? currencySymbol;
  final String? startDate;
  final String? endDate;
  final List<DashboardDayBreakdown> dailyBreakdown;

  ReportSummaryResponse({
    required this.summary,
    double? totalSales,
    this.tipsTotal = 0.0,
    this.averageOrderValue = 0.0,
    this.currencyCode,
    this.currencySymbol,
    this.startDate,
    this.endDate,
    this.dailyBreakdown = const [],
  }) : totalSales = totalSales ?? summary.netSales;
}

/// REST API client for Simple POS Reports endpoint:
/// - `GET /api/v1/reports/summary?business_id=<id>` (today by default)
/// - `GET /api/v1/reports/summary?business_id=<id>&start_date=YYYY-MM-DD&end_date=YYYY-MM-DD`
class PosReportApiService {
  static const String baseUrl = PosAuthApiService.baseUrl;
  static const Duration _timeout = Duration(seconds: 25);

  String _formatYmd(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Uri _buildUri({
    required int businessId,
    DateTime? startDate,
    DateTime? endDate,
  }) {
    final params = <String, String>{
      'business_id': businessId.toString(),
      if (startDate != null) 'start_date': _formatYmd(startDate),
      if (endDate != null) 'end_date': _formatYmd(endDate),
    };
    return Uri.parse('$baseUrl/reports/summary').replace(queryParameters: params);
  }

  Map<String, String> _authHeaders(String accessToken) => {
        'Authorization': 'Bearer $accessToken',
        'Accept': 'application/json',
      };

  /// `GET https://test.tokyotoro.uk/api/v1/reports/summary?business_id=<id>[&start_date=...&end_date=...]`
  Future<ReportSummaryResponse> getSummary({
    required String accessToken,
    required int businessId,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    try {
      final uri = _buildUri(
        businessId: businessId,
        startDate: startDate,
        endDate: endDate,
      );
      final res = await http
          .get(uri, headers: _authHeaders(accessToken))
          .timeout(_timeout);

      debugPrint(
        '[POS-REPORT] GET $uri -> ${res.statusCode} body=${res.body}',
      );
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final data = _extractDataMap(decoded);
      return _parseReport(data);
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
      throw PosApiException(message: 'Failed to load sales report: $e');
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

  ReportSummaryResponse _parseReport(Map<String, dynamic> root) {
    final summaryBlock = _asMap(root['summary']) ??
        _asMap(root['totals']) ??
        _asMap(root['overview']) ??
        _asMap(root['sales']);
    final paymentsMap = _asMap(root['payments']) ??
        _asMap(root['payment_breakdown']) ??
        _asMap(root['payment_methods']) ??
        _asMap(summaryBlock?['payments']) ??
        _asMap(summaryBlock?['payment_breakdown']);

    final sources = <Map<String, dynamic>>[
      root,
      if (summaryBlock != null) summaryBlock,
      if (paymentsMap != null) paymentsMap,
    ];

    final totalSales = _pickDouble(sources, const [
          'total_sales',
          'grand_total',
          'sales_total',
          'revenue',
          'gross_sales',
          'net_sales',
        ]) ??
        0.0;

    final grossSales = _pickDouble(sources, const [
          'gross_sales',
          'subtotal',
          'total_sales',
        ]) ??
        totalSales;

    final netSales = _pickDouble(sources, const [
          'net_sales',
          'total_sales',
        ]) ??
        totalSales;

    final totalDiscounts = _pickDouble(sources, const [
          'total_discounts',
          'discount_total',
          'discounts',
        ]) ??
        0.0;

    final taxCollected = _pickDouble(sources, const [
          'total_tax',
          'tax_collected',
          'tax_total',
          'tax',
        ]) ??
        0.0;

    final tipsTotal = _pickDouble(sources, const [
          'total_tips',
          'tips_total',
          'tip_total',
          'tips_collected',
          'tips',
        ]) ??
        0.0;

    final averageOrderValue = _pickDouble(sources, const [
          'average_order_value',
          'avg_order_value',
          'aov',
        ]) ??
        0.0;

    final completedOrders = _pickInt(sources, const [
          'completed_orders',
          'total_orders',
          'orders_count',
          'order_count',
          'transactions_count',
        ]) ??
        0;

    final refundedOrders = _pickInt(sources, const [
          'refunded_orders',
          'refunds_count',
          'refund_count',
        ]) ??
        0;

    double cashTotal = _pickAmount(sources, const [
          'cash_amount',
          'cash_total',
          'cash_received',
          'cash_sales',
          'cash',
        ]) ??
        0.0;

    double cardTotal = _pickAmount(sources, const [
          'card_amount',
          'card_total',
          'card_received',
          'card_sales',
          'card',
        ]) ??
        0.0;

    double splitTotal = _pickAmount(sources, const [
          'split_amount',
          'split_total',
          'split_order_total',
          'split_sales',
          'split',
        ]) ??
        0.0;

    int splitCount = _pickInt(sources, const [
          'split_order_count',
          'split_orders',
          'split_count',
        ]) ??
        0;

    // Also support list-shaped payment_breakdown: [{payment_method: "cash", total: 19.4, count: 2}]
    final rawPaymentList = root['payment_breakdown'] ??
        root['payment_methods'] ??
        root['payments'];
    if (rawPaymentList is List) {
      for (final entry in rawPaymentList) {
        if (entry is! Map<String, dynamic>) continue;
        final method = (entry['payment_method'] ?? entry['method'] ?? entry['type'])
            ?.toString()
            .trim()
            .toLowerCase();
        final amt = _asDouble(
              entry['amount'] ??
                  entry['total'] ??
                  entry['total_amount'] ??
                  entry['total_sales'],
            ) ??
            0.0;
        final cnt = _asInt(entry['count'] ?? entry['orders_count'] ?? entry['orders']) ?? 0;
        if (method == 'cash' && cashTotal == 0) {
          cashTotal = amt;
        } else if (method == 'card' && cardTotal == 0) {
          cardTotal = amt;
        } else if (method == 'split') {
          if (splitTotal == 0) splitTotal = amt;
          if (splitCount == 0) splitCount = cnt;
        }
      }
    }

    // Parse daily_breakdown
    final dailyBreakdown = <DashboardDayBreakdown>[];
    final rawBreakdown = root['daily_breakdown'] ?? summaryBlock?['daily_breakdown'];
    if (rawBreakdown is List) {
      for (final entry in rawBreakdown) {
        if (entry is Map<String, dynamic>) {
          dailyBreakdown.add(DashboardDayBreakdown(
            date: entry['date']?.toString() ?? '',
            totalSales: _asDouble(entry['total_sales'] ?? entry['sales']) ?? 0.0,
            totalOrders: _asInt(entry['total_orders'] ?? entry['orders']) ?? 0,
            cashAmount: _asDouble(entry['cash_amount'] ?? entry['cash_total']) ?? 0.0,
            cardAmount: _asDouble(entry['card_amount'] ?? entry['card_total']) ?? 0.0,
          ));
        }
      }
    }

    // Parse top / best-selling items
    final topItems = <ItemSalesSummary>[];
    final rawTop = root['top_items'] ??
        root['best_selling_items'] ??
        root['top_products'] ??
        summaryBlock?['top_items'];
    if (rawTop is List) {
      for (final entry in rawTop) {
        if (entry is Map<String, dynamic>) {
          topItems.add(ItemSalesSummary(
            itemName: entry['item_name']?.toString() ??
                entry['item_name_snapshot']?.toString() ??
                entry['name']?.toString() ??
                'Item',
            quantitySold: _asInt(
                  entry['quantity_sold'] ??
                      entry['total_quantity'] ??
                      entry['quantity'] ??
                      entry['qty'],
                ) ??
                0,
            revenue: _asDouble(
                  entry['revenue'] ??
                      entry['total_revenue'] ??
                      entry['total_sales'] ??
                      entry['total'],
                ) ??
                0.0,
          ));
        }
      }
    }

    // Parse sales by cashier / staff
    final cashierSales = <CashierSalesSummary>[];
    final rawCashiers = root['cashier_sales'] ??
        root['sales_by_cashier'] ??
        root['staff_sales'] ??
        root['cashiers'] ??
        summaryBlock?['cashier_sales'];
    if (rawCashiers is List) {
      for (final entry in rawCashiers) {
        if (entry is Map<String, dynamic>) {
          cashierSales.add(CashierSalesSummary(
            cashierName: entry['cashier_name']?.toString() ??
                entry['staff_name']?.toString() ??
                entry['name']?.toString() ??
                'Staff',
            orderCount: _asInt(
                  entry['order_count'] ??
                      entry['orders_count'] ??
                      entry['total_orders'] ??
                      entry['orders'],
                ) ??
                0,
            totalSales: _asDouble(
                  entry['total_sales'] ??
                      entry['sales'] ??
                      entry['revenue'] ??
                      entry['total'],
                ) ??
                0.0,
          ));
        }
      }
    }

    return ReportSummaryResponse(
      summary: ReportSummary(
        grossSales: grossSales,
        totalDiscounts: totalDiscounts,
        netSales: netSales,
        taxCollected: taxCollected,
        completedOrders: completedOrders,
        refundedOrders: refundedOrders,
        cashTotal: cashTotal,
        cardTotal: cardTotal,
        splitOrderTotal: splitTotal,
        splitOrderCount: splitCount,
        topItems: topItems,
        cashierSales: cashierSales,
      ),
      totalSales: totalSales,
      tipsTotal: tipsTotal,
      averageOrderValue: averageOrderValue,
      currencyCode: root['currency_code']?.toString(),
      currencySymbol: root['currency_symbol']?.toString(),
      startDate: root['start_date']?.toString(),
      endDate: root['end_date']?.toString(),
      dailyBreakdown: dailyBreakdown,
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
}
