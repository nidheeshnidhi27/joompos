import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class JoopayTerminalDevice {
  final String id;
  final String serialNumber;
  final String deviceType;

  const JoopayTerminalDevice({
    required this.id,
    required this.serialNumber,
    required this.deviceType,
  });

  factory JoopayTerminalDevice.fromJson(Map<String, dynamic> json) {
    return JoopayTerminalDevice(
      id: (json['id'] as String?)?.trim() ?? '',
      serialNumber: (json['serial_number'] as String?)?.trim() ?? '',
      deviceType: (json['device_type'] as String?)?.trim() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'serial_number': serialNumber,
    'device_type': deviceType,
  };

  String get displayLabel {
    final sn = serialNumber.isEmpty ? 'Unknown S/N' : serialNumber;
    final dt = deviceType.isEmpty ? 'Terminal' : deviceType;
    return '$dt  ·  $sn';
  }
}

class JoopayMerchantSession {
  final int merchantId;
  final String merchantName;
  final String merchantEmail;
  final String joopayAccountId;
  final String sdkKey;
  final int userId;
  final String userName;
  final String userEmail;
  final String userRole;
  final List<JoopayTerminalDevice> terminals;
  final String selectedTerminalId;
  final double platformFeePercent;
  final Map<String, double>? feeTierRules;

  const JoopayMerchantSession({
    required this.merchantId,
    required this.merchantName,
    required this.merchantEmail,
    required this.joopayAccountId,
    this.sdkKey = '',
    required this.userId,
    required this.userName,
    required this.userEmail,
    required this.userRole,
    required this.terminals,
    required this.selectedTerminalId,
    this.platformFeePercent = 1.0,
    this.feeTierRules,
  });

  JoopayMerchantSession copyWith({
    int? merchantId,
    String? merchantName,
    String? merchantEmail,
    String? joopayAccountId,
    String? sdkKey,
    int? userId,
    String? userName,
    String? userEmail,
    String? userRole,
    List<JoopayTerminalDevice>? terminals,
    String? selectedTerminalId,
    double? platformFeePercent,
    Map<String, double>? feeTierRules,
    bool clearFeeTierRules = false,
  }) {
    return JoopayMerchantSession(
      merchantId: merchantId ?? this.merchantId,
      merchantName: merchantName ?? this.merchantName,
      merchantEmail: merchantEmail ?? this.merchantEmail,
      joopayAccountId: joopayAccountId ?? this.joopayAccountId,
      sdkKey: sdkKey ?? this.sdkKey,
      userId: userId ?? this.userId,
      userName: userName ?? this.userName,
      userEmail: userEmail ?? this.userEmail,
      userRole: userRole ?? this.userRole,
      terminals: terminals ?? this.terminals,
      selectedTerminalId: selectedTerminalId ?? this.selectedTerminalId,
      platformFeePercent: platformFeePercent ?? this.platformFeePercent,
      feeTierRules: clearFeeTierRules
          ? null
          : (feeTierRules ?? this.feeTierRules),
    );
  }
}

class JoopayAuthResult {
  final bool success;
  final String message;
  final JoopayMerchantSession? session;
  final String? errorMessage;

  const JoopayAuthResult({
    required this.success,
    required this.message,
    this.session,
    this.errorMessage,
  });
}

class JoopayAuthService {
  static const String _apiBaseUrl = 'https://dashboard.joopay.co.uk/api/v1';
  static const String _authEndpoint = '/merchant/auth';

  static const String _prefsKeySessionJson = 'joopay_merchant_session_v1';

  static Future<JoopayAuthResult> login({
    required String username,
    required String password,
  }) async {
    try {
      final uri = Uri.parse('$_apiBaseUrl$_authEndpoint');
      final response = await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode(<String, String>{
              'username': username.trim(),
              'password': password,
            }),
          )
          .timeout(const Duration(seconds: 20));

      final dynamic body = response.body.isEmpty
          ? null
          : jsonDecode(response.body);
      final ok = response.statusCode >= 200 && response.statusCode < 300;
      final data = body is Map<String, dynamic> ? body : <String, dynamic>{};

      final String message =
          (data['message'] as String?) ??
          (ok ? 'Authentication successful' : 'Authentication failed');
      final bool success = ok && (data['success'] == true);

      if (!success) {
        return JoopayAuthResult(
          success: false,
          message: message,
          errorMessage: message,
        );
      }

      final session = _parseSession(data);
      if (session == null) {
        return JoopayAuthResult(
          success: false,
          message: 'Login response is missing merchant data.',
          errorMessage: 'Login response is missing merchant data.',
        );
      }

      return JoopayAuthResult(
        success: true,
        message: message,
        session: session,
      );
    } catch (error) {
      final msg = error.toString().replaceFirst('Exception: ', '');
      return JoopayAuthResult(
        success: false,
        message: 'Login error. Please try again.',
        errorMessage: msg,
      );
    }
  }

  static Map<String, double>? _parseFeeTierRules(dynamic raw) {
    if (raw is! Map<String, dynamic>) return null;
    final Map<String, double> result = {};
    for (final entry in raw.entries) {
      final key = entry.key.toString();
      final val = entry.value;
      if (key.isEmpty) continue;
      double? parsed;
      if (val is num) parsed = val.toDouble();
      if (val is String) parsed = double.tryParse(val.trim());
      if (parsed != null) result[key] = parsed;
    }
    return result.isEmpty ? null : result;
  }

  static JoopayMerchantSession? _parseSession(Map<String, dynamic> data) {
    final inner = data['data'] as Map<String, dynamic>?;
    if (inner == null) return null;
    final merchant = inner['merchant'] as Map<String, dynamic>?;
    final user = inner['user'] as Map<String, dynamic>?;
    final terminalsMap = inner['terminals'] as Map<String, dynamic>?;
    final joopayAccountId =
        (merchant?['joopay_account_id'] as String?)?.trim() ?? '';
    final sdkKey = (merchant?['sdk_key'] as String?)?.trim() ?? '';
    if (joopayAccountId.isEmpty) return null;

    final rawPfp = merchant?['platform_fee_percent'];
    final platformFeePercent = (rawPfp is num
        ? rawPfp.toDouble()
        : (rawPfp is String ? (double.tryParse(rawPfp.trim()) ?? 1.0) : 1.0));
    final feeTierRules = _parseFeeTierRules(merchant?['fee_tier_rules']);

    final rawTerminals = terminalsMap?['items'] as List<dynamic>? ?? const [];
    final List<JoopayTerminalDevice> terminals = rawTerminals
        .whereType<Map<String, dynamic>>()
        .map((e) => JoopayTerminalDevice.fromJson(e))
        .where((t) => t.id.isNotEmpty)
        .toList();

    final selectedTerminalId = terminals.isNotEmpty ? terminals.first.id : '';

    return JoopayMerchantSession(
      merchantId: (merchant?['id'] as num?)?.toInt() ?? 0,
      merchantName: (merchant?['name'] as String?)?.trim() ?? '',
      merchantEmail: (merchant?['email'] as String?)?.trim() ?? '',
      joopayAccountId: joopayAccountId,
      sdkKey: sdkKey,
      userId: (user?['id'] as num?)?.toInt() ?? 0,
      userName: (user?['name'] as String?)?.trim() ?? '',
      userEmail: (user?['email'] as String?)?.trim() ?? '',
      userRole: (user?['role'] as String?)?.trim() ?? '',
      terminals: terminals,
      selectedTerminalId: selectedTerminalId,
      platformFeePercent: platformFeePercent,
      feeTierRules: feeTierRules,
    );
  }

  static Future<void> saveSession(JoopayMerchantSession session) async {
    final prefs = await SharedPreferences.getInstance();
    final Map<String, dynamic>? feeTierJson = session.feeTierRules?.map(
      (k, v) => MapEntry(k, v),
    );
    final json = <String, dynamic>{
      'merchantId': session.merchantId,
      'merchantName': session.merchantName,
      'merchantEmail': session.merchantEmail,
      'joopayAccountId': session.joopayAccountId,
      'sdkKey': session.sdkKey,
      'userId': session.userId,
      'userName': session.userName,
      'userEmail': session.userEmail,
      'userRole': session.userRole,
      'terminals': session.terminals.map((t) => t.toJson()).toList(),
      'selectedTerminalId': session.selectedTerminalId,
      'platformFeePercent': session.platformFeePercent,
      'feeTierRules': feeTierJson,
    };
    await prefs.setString(_prefsKeySessionJson, jsonEncode(json));
  }

  static Future<JoopayMerchantSession?> loadSession() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKeySessionJson);
    if (raw == null || raw.isEmpty) return null;
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final joopayAccountId =
          (decoded['joopayAccountId'] as String?)?.trim() ?? '';
      if (joopayAccountId.isEmpty) return null;
      final terminalsRaw = decoded['terminals'] as List<dynamic>? ?? const [];
      final terminals = terminalsRaw
          .whereType<Map<String, dynamic>>()
          .map((e) => JoopayTerminalDevice.fromJson(e))
          .where((t) => t.id.isNotEmpty)
          .toList();
      final selected =
          (decoded['selectedTerminalId'] as String?)?.trim() ??
          (terminals.isNotEmpty ? terminals.first.id : '');
      final rawPfp = decoded['platformFeePercent'];
      final platformFeePercent = (rawPfp is num
          ? rawPfp.toDouble()
          : (rawPfp is String ? (double.tryParse(rawPfp.trim()) ?? 1.0) : 1.0));
      final feeTierRules = _parseFeeTierRules(decoded['feeTierRules']);
      return JoopayMerchantSession(
        merchantId: (decoded['merchantId'] as num?)?.toInt() ?? 0,
        merchantName: (decoded['merchantName'] as String?)?.trim() ?? '',
        merchantEmail: (decoded['merchantEmail'] as String?)?.trim() ?? '',
        joopayAccountId: joopayAccountId,
        sdkKey: (decoded['sdkKey'] as String?)?.trim() ?? '',
        userId: (decoded['userId'] as num?)?.toInt() ?? 0,
        userName: (decoded['userName'] as String?)?.trim() ?? '',
        userEmail: (decoded['userEmail'] as String?)?.trim() ?? '',
        userRole: (decoded['userRole'] as String?)?.trim() ?? '',
        terminals: terminals,
        selectedTerminalId: selected,
        platformFeePercent: platformFeePercent,
        feeTierRules: feeTierRules,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefsKeySessionJson);
  }
}
