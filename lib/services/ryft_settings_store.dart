import 'package:shared_preferences/shared_preferences.dart';

class RyftSettings {
  final String terminalId;
  final String subAccountId;
  final String apiKey;
  final double platformFeePercent;

  const RyftSettings({
    required this.terminalId,
    required this.subAccountId,
    required this.apiKey,
    required this.platformFeePercent,
  });

  bool get isComplete => true;
}

class RyftSettingsStore {
  static const String _hardcodedTerminalId = 'tml_01M1B3Z0B7GT3J8WY7QXYZEMVD';
  static const String _hardcodedSubAccountId =
      'ac_c8ed2d76-8390-447f-9880-8daa9f8c6f6a';
  static const String _hardcodedApiKey =
      'sk_ZB+BsSsD4jo4wiZZ+mvvFvVzVMeFTN7/ZnoS2ozUzZTbvnvsPaO4jAnnNVcAofWB';
  static const double _hardcodedPlatformFeePercent = 1.0;

  static const RyftSettings _hardcoded = RyftSettings(
    terminalId: _hardcodedTerminalId,
    subAccountId: _hardcodedSubAccountId,
    apiKey: _hardcodedApiKey,
    platformFeePercent: _hardcodedPlatformFeePercent,
  );

  static Future<RyftSettings> load() async {
    return _hardcoded;
  }

  static Future<void> save(RyftSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('ryft_terminal_id', settings.terminalId.trim());
    await prefs.setString('ryft_sub_account_id', settings.subAccountId.trim());
    await prefs.setString('ryft_api_key', settings.apiKey.trim());
    await prefs.setString(
      'ryft_platform_fee_percent',
      settings.platformFeePercent.toString(),
    );
  }
}
