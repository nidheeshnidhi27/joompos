import 'package:intl/intl.dart';

class Formatters {
  static String currency(double amount, {String symbol = '£'}) {
    final isNeg = amount < 0;
    final absVal = amount.abs();
    final formatted = NumberFormat('#,##0.00').format(absVal);
    return isNeg ? '-$symbol$formatted' : '$symbol$formatted';
  }

  static String dateTime(DateTime dt) {
    return DateFormat('dd MMM yyyy, HH:mm').format(dt);
  }

  static String shortDate(DateTime dt) {
    return DateFormat('dd MMM yyyy').format(dt);
  }

  static String timeOnly(DateTime dt) {
    return DateFormat('HH:mm:ss').format(dt);
  }
}
