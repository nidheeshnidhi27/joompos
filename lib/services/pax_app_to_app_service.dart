import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Native Android App-to-App bridge for Ryft / STS Payments on PAX terminals.
///
/// When JOOMPOS runs directly on the same PAX terminal as STS Payments
/// (`com.stspayments.pax.v2` in Production, `com.stspayments.pax.v2.test` in Test),
/// launching the STS app via Intent immediately after `POST /v1/in-person/terminals/{id}/payment`
/// brings the PAX card tap/insert screen to the foreground. Once payment polling
/// finishes, [bringAppToForeground] returns focus cleanly to JOOMPOS.
class PaxAppToAppService {
  static const MethodChannel _channel = MethodChannel('com.joopay/pax_app_to_app');

  static const String productionPackage = 'com.stspayments.pax.v2';
  static const String testPackage = 'com.stspayments.pax.v2.test';

  /// Launches the installed STS Payments PAX app to the foreground.
  /// Returns `true` if launched on this device, or `false` if not installed (e.g. non-PAX device).
  static Future<bool> launchPaymentApp({
    String packageName = productionPackage,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>(
        'launchPaxPaymentApp',
        {'packageName': packageName},
      );
      final launched = res?['launched'] == true;
      if (launched) {
        debugPrint(
          '[PAX-A2A] Launched payment controller app: ${res?['packageName']}',
        );
      }
      return launched;
    } catch (e) {
      debugPrint('[PAX-A2A] launchPaymentApp skipped: $e');
      return false;
    }
  }

  /// Brings JOOMPOS (`MainActivity`) back to the foreground after a PAX payment completes.
  static Future<void> bringAppToForeground() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<dynamic>('bringAppToForeground');
    } catch (e) {
      debugPrint('[PAX-A2A] bringAppToForeground skipped: $e');
    }
  }

  /// Checks whether the STS Payments PAX app is installed on this device.
  static Future<bool> isPaymentAppInstalled({
    String packageName = productionPackage,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>(
        'isPaxPaymentAppInstalled',
        {'packageName': packageName},
      );
      return res?['installed'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Opens the PAXSTORE Marketplace detail page for [packageName] (`market://detail?id=...`).
  static Future<bool> openMarketplaceAppDetail({
    String packageName = productionPackage,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final opened = await _channel.invokeMethod<bool>(
        'openPaxMarketplaceDetail',
        {'packageName': packageName},
      );
      return opened == true;
    } catch (e) {
      debugPrint('[PAX-A2A] openMarketplaceAppDetail failed: $e');
      return false;
    }
  }
}
