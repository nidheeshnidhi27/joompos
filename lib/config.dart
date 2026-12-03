// Configuration for external payment integration (Ryft)
// Replace these placeholders with your actual endpoints and keys.
class AppConfig {
  static const ryftConnectUrl = 'https://your-ryft-host/api/connect';
  static const ryftStatusUrl = 'https://your-ryft-host/api/status';
  static const connectTimeoutSeconds = 60;
  static const pollIntervalSeconds = 2;
  static const double fallbackPlatformFeePercent = 1.0;
}

class PlatformFeeCalculator {
  static int calculateFeeCents({
    required int amountCents,
    double platformFeePercent = AppConfig.fallbackPlatformFeePercent,
    Map<String, double>? feeTierRules,
  }) {
    if (amountCents <= 0) return 0;

    double effectivePercent = platformFeePercent;
    if (feeTierRules != null && feeTierRules.isNotEmpty) {
      final amountMajor = amountCents / 100.0;
      double? matchedPercent;
      double? bestThreshold;
      for (final entry in feeTierRules.entries) {
        final key = entry.key.trim();
        final threshold = double.tryParse(
          key.replaceAll(RegExp(r'[^0-9.]'), ''),
        );
        if (threshold != null && amountMajor >= threshold) {
          if (bestThreshold == null || threshold > bestThreshold) {
            bestThreshold = threshold;
            matchedPercent = entry.value;
          }
        }
      }
      if (matchedPercent != null) {
        effectivePercent = matchedPercent;
      }
    }

    return ((amountCents * effectivePercent) / 100.0)
        .round()
        .clamp(0, amountCents);
  }
}
