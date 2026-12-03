import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

String _take(String s, int n) => s.length <= n ? s : s.substring(0, n);

class JooMessagingException implements Exception {
  final int statusCode;
  final String message;
  const JooMessagingException(this.statusCode, this.message);

  @override
  String toString() => 'JooMessagingException{$statusCode:$message}';
}

class JooMessagingService {
  static const String _baseSdk = 'https://justorderonline.uk/';
  static const _kTimeout = Duration(seconds: 15);

  static Map<String, String> _headers(String sdkKey) => {
    'X-API-KEY': sdkKey,
    'Content-Type': 'application/json',
  };

  static Future<void> sendEmail({
    required String sdkKey,
    required String to,
    required String toName,
    required String from,
    required String subject,
    required String body,
  }) async {
    if (sdkKey.trim().isEmpty) {
      throw const JooMessagingException(401, 'SDK key missing');
    }
    final url = '${_baseSdk}index.php/api/email';
    try {
      final payload = <String, dynamic>{
        'to': to,
        'to_name': toName,
        'from': from,
        'subject': subject,
        'body': body,
      };
      final resp = await http
          .post(
            Uri.parse(url),
            headers: _headers(sdkKey),
            body: jsonEncode(payload),
          )
          .timeout(_kTimeout);
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return;
      }
      String msg = '';
      try {
        final j = jsonDecode(utf8.decode(resp.bodyBytes));
        if (j is Map) {
          final m = j['message'] ?? j['error'] ?? j['msg'];
          if (m is String) msg = m;
        }
      } catch (_) {}
      if (msg.isEmpty) msg = 'HTTP ${resp.statusCode}';
      throw JooMessagingException(resp.statusCode, msg);
    } on TimeoutException {
      throw const JooMessagingException(0, 'Request timed out');
    } on JooMessagingException {
      rethrow;
    } catch (e) {
      if (e is JooMessagingException) rethrow;
      throw JooMessagingException(0, _take(e.toString(), 160));
    }
  }

  static Future<void> sendSms({
    required String sdkKey,
    required String from,
    required String recipients,
    required String message,
    required String country,
    String schedule = '',
  }) async {
    if (sdkKey.trim().isEmpty) {
      throw const JooMessagingException(401, 'SDK key missing');
    }
    final url = '${_baseSdk}index.php/api/sms';
    try {
      final payload = <String, dynamic>{
        'from': from,
        'recipients': recipients,
        'message': message,
        'country': country,
        'schedule': schedule,
      };
      final resp = await http
          .post(
            Uri.parse(url),
            headers: _headers(sdkKey),
            body: jsonEncode(payload),
          )
          .timeout(_kTimeout);
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return;
      }
      String msg = '';
      try {
        final j = jsonDecode(utf8.decode(resp.bodyBytes));
        if (j is Map) {
          final m = j['message'] ?? j['error'] ?? j['msg'];
          if (m is String) msg = m;
        }
      } catch (_) {}
      if (msg.isEmpty) msg = 'HTTP ${resp.statusCode}';
      throw JooMessagingException(resp.statusCode, msg);
    } on TimeoutException {
      throw const JooMessagingException(0, 'Request timed out');
    } on JooMessagingException {
      rethrow;
    } catch (e) {
      if (e is JooMessagingException) rethrow;
      throw JooMessagingException(
        0,
        _take(e.toString(), 160),
      );
    }
  }
}

String buildPaymentRequestEmailHtml({
  required String merchantName,
  required String paymentUrl,
  required String amountFormatted,
  required String orderId,
  required int expiresInMinutes,
}) {
  final nameEsc = _htmlEscape(merchantName.isEmpty ? 'JOOPAY' : merchantName);
  final amountEsc = _htmlEscape(amountFormatted);
  final orderEsc = _htmlEscape(orderId);
  final urlEsc = _htmlEscape(paymentUrl);
  final expEsc = expiresInMinutes.clamp(1, 1440).toString();
  return '''<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta http-equiv="Content-Type" content="text/html; charset=utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="X-UA-Compatible" content="IE=edge" />
<style type="text/css">
body,table,td,a{-webkit-text-size-adjust:100%;-ms-text-size-adjust:100%;}
table,td{mso-table-lspace:0pt;mso-table-rspace:0pt;}
img{-ms-interpolation-mode:bicubic;border:0;height:auto;line-height:100%;outline:none;text-decoration:none;}
table{border-collapse:collapse !important;}
body{height:100% !important;margin:0 !important;padding:0 !important;width:100% !important;}
a[x-apple-data-detectors]{color:inherit !important;text-decoration:none !important;font-size:inherit !important;font-family:inherit !important;font-weight:inherit !important;line-height:inherit !important;}
@media screen and (max-width:480px){.mobile-hide{display:none !important;}.mobile-center{text-align:center !important;}}
div[style*="margin: 16px 0;"]{margin:0 !important;}
</style>
</head>
<body style="margin:0 !important;padding:0 !important;background-color:#eeeeee;" bgcolor="#eeeeee">
<table border="0" cellpadding="0" cellspacing="0" width="100%">
  <tr>
    <td align="center" style="background-color:#eeeeee;" bgcolor="#eeeeee">
      <table align="center" border="0" cellpadding="0" cellspacing="0" width="100%" style="max-width:600px;">
        <tr>
          <td align="center" valign="top" style="font-size:0;padding:35px;" bgcolor="#F44336">
            <div style="display:inline-block;max-width:100%;min-width:100px;vertical-align:top;width:100%;">
              <table align="left" border="0" cellpadding="0" cellspacing="0" width="100%" style="max-width:600px;">
                <tr>
                  <td align="left" valign="top" style="font-family:Open Sans,Helvetica,Arial,sans-serif;font-size:36px;font-weight:800;line-height:48px;" class="mobile-center">
                    <h1 style="font-size:32px;font-weight:800;margin:0;color:#ffffff;">$nameEsc</h1>
                  </td>
                </tr>
              </table>
            </div>
          </td>
        </tr>
        <tr>
          <td align="center" style="padding:35px 35px 20px 35px;background-color:#ffffff;" bgcolor="#ffffff">
            <table align="center" border="0" cellpadding="0" cellspacing="0" width="100%" style="max-width:600px;">
              <tr>
                <td align="center" style="font-family:Open Sans,Helvetica,Arial,sans-serif;font-size:16px;font-weight:400;line-height:24px;padding-top:25px;">
                  <h2 style="font-size:28px;font-weight:800;line-height:36px;color:#333333;margin:0;">Payment Request</h2>
                </td>
              </tr>
              <tr>
                <td align="left" style="font-family:Open Sans,Helvetica,Arial,sans-serif;font-size:16px;font-weight:400;line-height:24px;padding-top:14px;">
                  <p style="font-size:16px;font-weight:400;line-height:24px;color:#777777;">Dear Customer, please complete your payment of <strong>£$amountEsc</strong> for order <strong>#$orderEsc</strong>.</p>
                  <p style="font-size:15px;font-weight:400;line-height:22px;color:#777777;">This payment link expires in $expEsc minutes.</p>
                </td>
              </tr>
              <tr>
                <td align="left" style="padding-top:20px;padding-bottom:20px;">
                  <table cellspacing="0" cellpadding="0" border="0" width="100%">
                    <tr>
                      <td width="75%" align="left" bgcolor="#eeeeee" style="font-family:Open Sans,Helvetica,Arial,sans-serif;font-size:16px;font-weight:800;line-height:24px;padding:10px;">Order Reference</td>
                      <td width="25%" align="left" bgcolor="#eeeeee" style="font-family:Open Sans,Helvetica,Arial,sans-serif;font-size:16px;font-weight:800;line-height:24px;padding:10px;">#$orderEsc</td>
                    </tr>
                    <tr>
                      <td width="75%" align="left" style="font-family:Open Sans,Helvetica,Arial,sans-serif;font-size:16px;font-weight:800;line-height:24px;padding:10px;">Amount</td>
                      <td width="25%" align="left" style="font-family:Open Sans,Helvetica,Arial,sans-serif;font-size:16px;font-weight:800;line-height:24px;padding:10px;">£$amountEsc</td>
                    </tr>
                    <tr>
                      <td width="75%" align="left" bgcolor="#eeeeee" style="font-family:Open Sans,Helvetica,Arial,sans-serif;font-size:16px;font-weight:800;line-height:24px;padding:10px;">Expires in</td>
                      <td width="25%" align="left" bgcolor="#eeeeee" style="font-family:Open Sans,Helvetica,Arial,sans-serif;font-size:16px;font-weight:800;line-height:24px;padding:10px;">$expEsc min</td>
                    </tr>
                  </table>
                </td>
              </tr>
              <tr>
                <td align="center" style="padding:20px 0 10px 0;">
                  <table border="0" cellspacing="0" cellpadding="0">
                    <tr>
                      <td align="center" style="border-radius:5px;" bgcolor="#F44336">
                        <a href="$urlEsc" target="_blank" style="font-size:18px;font-family:Open Sans,Helvetica,Arial,sans-serif;color:#ffffff;text-decoration:none;border-radius:5px;background-color:#F44336;padding:15px 40px;border:1px solid #F44336;display:block;font-weight:700;">Pay Now</a>
                      </td>
                    </tr>
                  </table>
                </td>
              </tr>
              <tr>
                <td align="left" style="padding-top:16px;">
                  <p style="font-size:13px;line-height:18px;color:#777777;word-break:break-all;">Link: $urlEsc</p>
                </td>
              </tr>
            </table>
          </td>
        </tr>
        <tr>
          <td align="center" style="padding:35px;background-color:#ff7361;" bgcolor="#1b9ba3">
            <table align="center" border="0" cellpadding="0" cellspacing="0" width="100%" style="max-width:600px;">
              <tr>
                <td align="center" style="font-family:Open Sans,Helvetica,Arial,sans-serif;font-size:16px;font-weight:400;line-height:24px;padding-top:20px;padding-bottom:20px;">
                  <h5 style="font-size:17px;font-weight:600;line-height:26px;color:#ffffff;margin:0;">Click the "Pay Now" button above to complete your secure payment.</h5>
                </td>
              </tr>
            </table>
          </td>
        </tr>
      </table>
    </td>
  </tr>
</table>
</body>
</html>
''';
}

String _htmlEscape(String s) {
  return s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
}
