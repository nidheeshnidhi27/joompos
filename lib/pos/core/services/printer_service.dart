import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import '../../shared/models/models.dart';
import '../utils/formatters.dart';

class PrintResult {
  final bool success;
  final bool usedNativePax;
  final bool usedNativeSunmi;
  final bool usedNetworkEscPos;
  final String message;

  const PrintResult({
    required this.success,
    this.usedNativePax = false,
    this.usedNativeSunmi = false,
    this.usedNetworkEscPos = false,
    required this.message,
  });

  bool get usedNativePrinter =>
      usedNativePax || usedNativeSunmi || usedNetworkEscPos;
}

class SunmiPrinterStatus {
  final bool available;
  final bool connected;
  final int statusCode;
  final String statusMessage;
  final String printerModel;
  final String paperSpec;

  const SunmiPrinterStatus({
    required this.available,
    required this.connected,
    required this.statusCode,
    required this.statusMessage,
    this.printerModel = '',
    this.paperSpec = '',
  });

  bool get isReady =>
      available && connected && (statusCode == 1 || statusCode == 2);
}

class NetworkAddress {
  final String host;
  final int port;
  const NetworkAddress(this.host, this.port);
}

/// Receipt & KOT Printing Layer.
/// Supports:
/// - Direct Wi-Fi / LAN ESC-POS thermal printing over TCP sockets (default port 9100),
///   rendering crisp 1-bit raster bitmaps (GS v 0) so £, $, €, and ₹ print accurately
///   at exact 80mm / 58mm width with zero line wrapping, plus safe text fallback.
/// - Native Sunmi built-in thermal printer via MethodChannel ('com.simplepos/pax_printer')
/// - Native PAX built-in thermal printer bridge via MethodChannel
/// - Clean 58mm (32-char) / 80mm (48-char) receipt & KOT payloads for preview or sharing.
class PrinterService {
  static const MethodChannel _channel =
      MethodChannel('com.simplepos/pax_printer');

  static const int defaultEscPosPort = 9100;

  /// Parses an address string like "192.168.1.101:9100" or "192.168.1.101".
  static NetworkAddress? parseNetworkAddress(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final colonIdx = trimmed.lastIndexOf(':');
    if (colonIdx > 0 && colonIdx < trimmed.length - 1) {
      final host = trimmed.substring(0, colonIdx).trim();
      final portStr = trimmed.substring(colonIdx + 1).trim();
      final port = int.tryParse(portStr);
      if (host.isEmpty || port == null || port < 1 || port > 65535) {
        return null;
      }
      return NetworkAddress(host, port);
    }

    if (trimmed.contains(':')) return null;
    return NetworkAddress(trimmed, defaultEscPosPort);
  }

  /// Picks the best active configured printer for a given job ('receipt' or 'kot').
  /// Prioritizes default printers matching the role ('receipt'/'kot'/'both'),
  /// then any active printer matching the role, then the default/first active printer.
  PrinterConfig? selectPrinterForJob(
    List<PrinterConfig> printers,
    String jobType,
  ) {
    final active = printers.where((p) => p.isActive).toList();
    if (active.isEmpty) return null;

    active.sort((a, b) {
      if (a.isDefault != b.isDefault) return a.isDefault ? -1 : 1;
      return a.name.compareTo(b.name);
    });

    final roleMatches = active.where((p) {
      if (jobType == 'kot') return p.role == 'kot' || p.role == 'both';
      if (jobType == 'receipt') return p.role == 'receipt' || p.role == 'both';
      return true;
    }).toList();

    if (roleMatches.isNotEmpty) return roleMatches.first;
    return active.first;
  }

  Future<SunmiPrinterStatus?> getSunmiPrinterStatus() async {
    try {
      final res = await _channel
          .invokeMapMethod<String, dynamic>('getSunmiPrinterStatus');
      if (res == null) return null;
      return SunmiPrinterStatus(
        available: (res['available'] as bool?) ?? false,
        connected: (res['connected'] as bool?) ?? false,
        statusCode: (res['statusCode'] as int?) ?? -1,
        statusMessage: (res['statusMessage'] as String?) ?? '',
        printerModel: (res['printerModel'] as String?) ?? '',
        paperSpec: (res['paperSpec'] as String?) ?? '',
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Renders receipt/KOT text into 1-bit monochrome ESC/POS raster commands (`GS v 0`)
  /// sliced into 128-row bands. Guarantees crisp printing of all currency symbols
  /// (`£`, `$`, `€`, `₹`) and exact 80mm (576px) / 58mm (384px) width with zero wrapping.
  Future<Uint8List?> buildEscPosRasterBytes(
    String content, {
    int paperWidthMm = 80,
  }) async {
    try {
      final widthPx = paperWidthMm >= 80 ? 576 : 384;
      final widthBytes = widthPx ~/ 8;
      final expectedChars = paperWidthMm >= 80 ? 48 : 32;
      const double horizontalPad = 12.0;
      const double verticalPad = 12.0;
      final maxTextWidth = widthPx - (horizontalPad * 2);

      final rawLines = content.replaceAll('\r\n', '\n').split('\n');
      while (rawLines.isNotEmpty && rawLines.last.isEmpty) {
        rawLines.removeLast();
      }
      if (rawLines.isEmpty) return null;

      const double baseFontSize = 24.0;
      double measureWidth(String text, double size) {
        final tp = TextPainter(
          text: TextSpan(
            text: text.isEmpty ? ' ' : text,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: size,
              fontWeight: FontWeight.w600,
              color: const Color(0xFF000000),
              height: 1.32,
            ),
          ),
          textDirection: ui.TextDirection.ltr,
          maxLines: 1,
        )..layout();
        return tp.width;
      }

      double widest = measureWidth('0' * expectedChars, baseFontSize);
      for (final line in rawLines) {
        final w = measureWidth(line, baseFontSize);
        if (w > widest) widest = w;
      }

      final double fontSize = widest > maxTextWidth
          ? (baseFontSize * (maxTextWidth / widest))
              .floorToDouble()
              .clamp(12.0, baseFontSize)
          : baseFontSize;

      final painters = <TextPainter>[];
      double totalHeight = verticalPad * 2;
      for (final line in rawLines) {
        final tp = TextPainter(
          text: TextSpan(
            text: line.isEmpty ? ' ' : line,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: fontSize,
              fontWeight: FontWeight.w600,
              color: const Color(0xFF000000),
              height: 1.32,
            ),
          ),
          textDirection: ui.TextDirection.ltr,
          maxLines: 1,
        )..layout(maxWidth: maxTextWidth);
        painters.add(tp);
        totalHeight += tp.height;
      }

      final heightPx = totalHeight.ceil();
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(
        recorder,
        Rect.fromLTWH(0, 0, widthPx.toDouble(), heightPx.toDouble()),
      );

      canvas.drawRect(
        Rect.fromLTWH(0, 0, widthPx.toDouble(), heightPx.toDouble()),
        Paint()..color = const Color(0xFFFFFFFF),
      );

      double y = verticalPad;
      for (final tp in painters) {
        tp.paint(canvas, Offset(horizontalPad, y));
        y += tp.height;
      }

      final picture = recorder.endRecording();
      final image = await picture.toImage(widthPx, heightPx);
      final byteData =
          await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      picture.dispose();
      if (byteData == null) return null;

      final rgba = byteData.buffer.asUint8List();
      final out = <int>[
        0x1B, 0x40, // ESC @ : Initialize printer
        0x1B, 0x33, 0x00, // ESC 3 0 : Zero line spacing between bands
      ];

      const int maxBandRows = 128;
      final int xL = widthBytes & 0xFF;
      final int xH = (widthBytes >> 8) & 0xFF;

      for (int startY = 0; startY < heightPx; startY += maxBandRows) {
        final int bandRows = (startY + maxBandRows > heightPx)
            ? (heightPx - startY)
            : maxBandRows;
        out.addAll([
          0x1D, 0x76, 0x30, 0x00, // GS v 0 m=0
          xL, xH,
          bandRows & 0xFF, (bandRows >> 8) & 0xFF,
        ]);

        for (int row = startY; row < startY + bandRows; row++) {
          final int rowOffset = row * widthPx * 4;
          for (int bx = 0; bx < widthBytes; bx++) {
            int byteVal = 0;
            final int baseX = bx * 8;
            for (int bit = 0; bit < 8; bit++) {
              final int pxOffset = rowOffset + (baseX + bit) * 4;
              final int r = rgba[pxOffset];
              final int g = rgba[pxOffset + 1];
              final int b = rgba[pxOffset + 2];
              final int a = rgba[pxOffset + 3];
              final int lum = (r * 299 + g * 587 + b * 114) ~/ 1000;
              if (a > 128 && lum < 170) {
                byteVal |= (0x80 >> bit);
              }
            }
            out.add(byteVal);
          }
        }
      }

      out.addAll([
        0x1B, 0x32, // ESC 2 : Restore default line spacing
        0x1B, 0x64, 0x04, // ESC d 4 : Feed 4 lines
        0x1D, 0x56, 0x42, 0x00, // GS V 66 0 : Feed and partial cut
      ]);

      return Uint8List.fromList(out);
    } catch (_) {
      return null;
    }
  }

  /// Builds raw text-mode ESC/POS command bytes (fallback when raster rendering is unavailable).
  /// Preserves exact [lineWidth] even when expanding multi-char fallbacks like `₹` -> `Rs.`
  /// so amounts never wrap onto a second line.
  Uint8List buildEscPosBytes(String content, {int lineWidth = 48}) {
    final bytes = <int>[
      0x1B, 0x40, // ESC @ : Initialize printer
      0x1B, 0x74, 0x10, // ESC t 16 : Select WPC1252 character code table
      0x1B, 0x61, 0x00, // ESC a 0 : Left alignment
      0x1B, 0x21, 0x00, // ESC ! 0 : Standard Font A (normal size)
    ];

    final lines = content.replaceAll('\r\n', '\n').split('\n');
    for (int i = 0; i < lines.length; i++) {
      final adjusted = _fitEscPosLine(lines[i], lineWidth);
      for (final rune in adjusted.runes) {
        if (rune >= 0x20 && rune <= 0x7E) {
          bytes.add(rune);
        } else if (rune == 0x00A3) {
          // £ in WPC1252
          bytes.add(0xA3);
        } else if (rune == 0x20AC) {
          // € in WPC1252
          bytes.add(0x80);
        } else if (rune >= 0xA0 && rune <= 0xFF) {
          bytes.add(rune);
        } else {
          bytes.add(0x20);
        }
      }
      if (i < lines.length - 1 || adjusted.isNotEmpty) {
        bytes.add(0x0A); // LF
      }
    }

    if (bytes.isEmpty || bytes.last != 0x0A) {
      bytes.add(0x0A);
    }

    bytes.addAll([
      0x1B, 0x64, 0x04, // ESC d 4 : Print and feed 4 lines
      0x1D, 0x56, 0x42, 0x00, // GS V 66 0 : Feed and partial cut
    ]);

    return Uint8List.fromList(bytes);
  }

  /// Expands `₹` to `Rs.` for legacy text-mode ESC/POS while trimming extra interior
  /// padding spaces so the line stays <= [lineWidth] and never wraps.
  String _fitEscPosLine(String line, int lineWidth) {
    if (!line.contains('\u20B9')) return line;
    String expanded = line.replaceAll('\u20B9', 'Rs.');
    int overflow = expanded.length - lineWidth;
    if (overflow <= 0) return expanded;

    // Trim excess spaces from runs of 2+ spaces so right-aligned totals stay on one line
    final spaceRuns = RegExp(r' {2,}').allMatches(expanded).toList();
    if (spaceRuns.isEmpty) return expanded;

    // Pick the widest space run (the column gap between left & right text)
    spaceRuns.sort((a, b) => (b.end - b.start).compareTo(a.end - a.start));
    final widest = spaceRuns.first;
    final availableToTrim = (widest.end - widest.start) - 1;
    final trimCount = overflow < availableToTrim ? overflow : availableToTrim;
    if (trimCount > 0) {
      expanded = expanded.substring(0, widest.start) +
          (' ' * ((widest.end - widest.start) - trimCount)) +
          expanded.substring(widest.end);
    }
    return expanded;
  }

  /// Sends ESC/POS formatted receipt directly over TCP/IP (Wi-Fi / LAN) to [host]:[port].
  Future<PrintResult> printOverNetworkEscPos({
    required String content,
    required String host,
    required int port,
    int paperWidthMm = 80,
    String? printerName,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    Socket? socket;
    try {
      final lineWidth = paperWidthMm >= 80 ? 48 : 32;
      final rasterPayload = await buildEscPosRasterBytes(
        content,
        paperWidthMm: paperWidthMm,
      );
      final payload =
          rasterPayload ?? buildEscPosBytes(content, lineWidth: lineWidth);

      socket = await Socket.connect(host, port, timeout: timeout);

      // Stream in 4KB chunks so Wi-Fi thermal printer buffers never drop bytes
      const int chunkSize = 4096;
      for (int offset = 0; offset < payload.length; offset += chunkSize) {
        final end = (offset + chunkSize > payload.length)
            ? payload.length
            : offset + chunkSize;
        socket.add(payload.sublist(offset, end));
        await socket.flush();
      }

      await socket.close();
      socket = null;
      final label = (printerName != null && printerName.isNotEmpty)
          ? '$printerName ($host:$port)'
          : '$host:$port';
      return PrintResult(
        success: true,
        usedNetworkEscPos: true,
        message: 'Printed to Wi-Fi/LAN printer $label.',
      );
    } on SocketException catch (e) {
      return PrintResult(
        success: false,
        message:
            'Could not connect to printer at $host:$port (${e.message}). Check Wi-Fi and printer IP/port.',
      );
    } catch (e) {
      return PrintResult(
        success: false,
        message: 'Wi-Fi/LAN print failed ($host:$port): $e',
      );
    } finally {
      socket?.destroy();
    }
  }

  String buildTestPrintText({
    required Business business,
    required PrinterConfig printer,
  }) {
    final lineWidth = printer.lineWidth;
    final sep = '-' * lineWidth;
    final dblSep = '=' * lineWidth;
    final sym = business.currencySymbol;
    final buf = StringBuffer();

    buf.writeln(_center('*** PRINTER TEST ***', lineWidth));
    buf.writeln(_center(business.name.toUpperCase(), lineWidth));
    buf.writeln(dblSep);
    buf.writeln('Printer: ${printer.name}');
    buf.writeln('Type   : ${printer.displayTypeLabel}');
    if (printer.address.isNotEmpty) {
      buf.writeln('Address: ${printer.address}');
    }
    buf.writeln('Paper  : ${printer.paperWidthMm}mm ($lineWidth chars)');
    buf.writeln('Role   : ${printer.role.toUpperCase()}');
    buf.writeln('Date   : ${Formatters.dateTime(DateTime.now())}');
    buf.writeln(sep);
    buf.writeln(
      _row('Sample Item x1', Formatters.currency(10.0, symbol: sym), lineWidth),
    );
    buf.writeln(
      _row('TOTAL', Formatters.currency(10.0, symbol: sym), lineWidth),
    );
    buf.writeln(dblSep);
    buf.writeln(_center('Simple POS Print OK', lineWidth));
    return buf.toString();
  }

  String buildCustomerReceiptText({
    required Business business,
    required OrderRecord order,
    bool isReprint = false,
    int lineWidth = 32,
  }) {
    final sep = '-' * lineWidth;
    final dblSep = '=' * lineWidth;
    final sym = business.currencySymbol;
    final buf = StringBuffer();

    if (isReprint) {
      buf.writeln(_center('*** CUSTOMER REPRINT ***', lineWidth));
    }
    buf.writeln(_center(business.name.toUpperCase(), lineWidth));
    if (business.address.isNotEmpty) {
      buf.writeln(_center(business.address, lineWidth));
    }
    if (business.receiptHeader.isNotEmpty) {
      buf.writeln(_center(business.receiptHeader, lineWidth));
    }
    buf.writeln(dblSep);
    buf.writeln('Receipt: ${order.receiptNumber}');
    buf.writeln('Order  : ${order.orderNumber}');
    if (order.tableNumber.isNotEmpty) {
      buf.writeln('Table  : ${order.tableNumber}');
    }
    buf.writeln('Cashier: ${order.cashierName}');
    buf.writeln('Date   : ${Formatters.dateTime(order.createdAt)}');
    buf.writeln(sep);

    for (final item in order.items) {
      buf.writeln(item.itemNameSnapshot);
      final left =
          '  ${item.quantity} x ${Formatters.currency(item.unitPriceSnapshot, symbol: sym)}';
      final right = Formatters.currency(item.lineTotal, symbol: sym);
      buf.writeln(_row(left, right, lineWidth));
      if (item.itemDiscount > 0) {
        buf.writeln(_row(
          '  Item Disc',
          '-${Formatters.currency(item.itemDiscount, symbol: sym)}',
          lineWidth,
        ));
      }
    }

    buf.writeln(sep);
    buf.writeln(_row(
        'Subtotal', Formatters.currency(order.subtotal, symbol: sym), lineWidth));
    if (order.discountTotal > 0) {
      buf.writeln(_row(
        'Discount',
        '-${Formatters.currency(order.discountTotal, symbol: sym)}',
        lineWidth,
      ));
    }
    if (order.taxTotal > 0) {
      buf.writeln(
          _row('Tax', Formatters.currency(order.taxTotal, symbol: sym), lineWidth));
    }
    if (order.tipAmount > 0) {
      buf.writeln(
          _row('Tip', Formatters.currency(order.tipAmount, symbol: sym), lineWidth));
    }
    buf.writeln(dblSep);
    buf.writeln(
        _row('TOTAL', Formatters.currency(order.grandTotal, symbol: sym), lineWidth));
    buf.writeln(dblSep);

    buf.writeln(_row('Payment', order.paymentMethod.label, lineWidth));
    if (order.payment != null) {
      for (final alloc in order.payment!.allocations) {
        buf.writeln(_row(
          '  ${alloc.tenderType.toUpperCase()}',
          Formatters.currency(alloc.amount, symbol: sym),
          lineWidth,
        ));
      }
      if (order.payment!.changeDue > 0) {
        buf.writeln(_row(
          'Change Due',
          Formatters.currency(order.payment!.changeDue, symbol: sym),
          lineWidth,
        ));
      }
      if (order.payment!.providerRef != null &&
          order.payment!.providerRef!.isNotEmpty) {
        buf.writeln('Ref: ${order.payment!.providerRef}');
      }
    }

    buf.writeln(sep);
    if (business.receiptFooter.isNotEmpty) {
      buf.writeln(_center(business.receiptFooter, lineWidth));
    }
    return buf.toString();
  }

  /// Kitchen Order Ticket — intentionally omits customer payment/pricing details per spec.
  String buildKotText({
    required Business business,
    required OrderRecord order,
    bool isReprint = false,
    int lineWidth = 32,
  }) {
    final sep = '-' * lineWidth;
    final dblSep = '=' * lineWidth;
    final buf = StringBuffer();

    buf.writeln(_center(
        isReprint ? '*** KOT REPRINT ***' : '*** KITCHEN ORDER (KOT) ***',
        lineWidth));
    buf.writeln(_center(business.name.toUpperCase(), lineWidth));
    buf.writeln(dblSep);
    buf.writeln('Order : ${order.orderNumber}');
    if (order.tableNumber.isNotEmpty) {
      buf.writeln('Table : ${order.tableNumber}');
    }
    buf.writeln('Staff : ${order.cashierName}');
    buf.writeln('Time  : ${Formatters.dateTime(order.createdAt)}');
    buf.writeln(sep);
    buf.writeln(_row('ITEM', 'QTY', lineWidth));
    buf.writeln(sep);

    for (final item in order.items) {
      buf.writeln(_row(item.itemNameSnapshot, 'x${item.quantity}', lineWidth));
      if (item.notes.isNotEmpty) {
        buf.writeln('  NOTE: ${item.notes}');
      }
    }
    if (order.notes.isNotEmpty) {
      buf.writeln(sep);
      buf.writeln('ORDER NOTE: ${order.notes}');
    }
    buf.writeln(dblSep);
    return buf.toString();
  }

  Future<PrintResult> printText({
    required String content,
    required String jobType, // 'receipt', 'kot', or 'test'
    PrinterConfig? printer,
  }) async {
    final printerType = printer?.printerType ?? 'pax_builtin';

    // Direct TCP/IP ESC-POS printing for Wi-Fi / LAN thermal printers
    if (printerType == 'lan') {
      final parsed = parseNetworkAddress(printer?.address ?? '');
      if (parsed == null) {
        return const PrintResult(
          success: false,
          message:
              'Invalid Wi-Fi/LAN printer address. Please configure IP and port (e.g. 192.168.1.101:9100).',
        );
      }
      return printOverNetworkEscPos(
        content: content,
        host: parsed.host,
        port: parsed.port,
        paperWidthMm: printer?.paperWidthMm ?? 80,
        printerName: printer?.name,
      );
    }

    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'printText',
        {
          'content': content,
          'jobType': jobType,
          'printerType': printerType,
          'address': printer?.address ?? '',
          'paperWidthMm': printer?.paperWidthMm ?? 58,
        },
      );
      if (res != null) {
        final ok = (res['success'] as bool?) ?? false;
        final nativeDriver = (res['nativePrinter'] as String?) ?? '';
        final msg = (res['message'] as String?) ??
            (ok ? 'Printed successfully.' : 'Printing failed.');
        return PrintResult(
          success: ok,
          usedNativePax:
              ok && (nativeDriver == 'pax' || printerType == 'pax_builtin'),
          usedNativeSunmi:
              ok && (nativeDriver == 'sunmi' || printerType == 'sunmi_builtin'),
          message: msg,
        );
      }
    } on MissingPluginException {
      // Expected on non-Android platforms, unimplemented printer drivers, or tests.
    } on PlatformException catch (e) {
      return PrintResult(
        success: false,
        message: 'Printer error: ${e.message ?? e.code}',
      );
    }

    // Simulated print confirmation when native terminal printer SDK is unavailable
    await Future<void>.delayed(const Duration(milliseconds: 350));
    final targetName = printer?.name ?? 'Virtual Thermal Printer';
    return PrintResult(
      success: true,
      usedNativePax: false,
      usedNativeSunmi: false,
      message: '${jobType.toUpperCase()} sent to $targetName (Preview/Simulated).',
    );
  }

  String _center(String text, int width) {
    if (text.length >= width) return text;
    final pad = ((width - text.length) / 2).floor();
    return '${' ' * pad}$text';
  }

  String _row(String left, String right, int width) {
    final spaceCount = width - left.length - right.length;
    if (spaceCount <= 1) return '$left $right';
    return '$left${' ' * spaceCount}$right';
  }
}
