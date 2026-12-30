import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pos_printer_platform_image_3/flutter_pos_printer_platform_image_3.dart';
import 'package:nyx_printer_flutter/nyx_printer.dart';
import 'package:nyx_printer_flutter/nyx_printer_definition.dart';

import 'dart:async';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'models/models.dart';
import 'network_printer.dart';
import 'upi_qr.dart';

class PrinterHelper {
  // Global hardware lock to prevent Bluetooth stack from crashing and lagging the app
  static bool _isPrintingHardware = false;

  static const _channel = MethodChannel('pos_printer');

  /// Why the last Bluetooth/WiFi/USB print failed, or null if it succeeded.
  static String? lastError;

  static Future<void> printShiftReceipt(SelectedPrinter? printer, bool isOpening, double amount, String storeId, String terminalId) async {
    if (printer == null) {
      debugPrint('No printer selected. Skipping shift receipt.');
      return;
    }

    final dateStr = DateTime.now().toString().substring(0, 16);
    final title = isOpening ? 'SHIFT OPENED' : 'SHIFT CLOSED';
    
    // 1. Internal AIDL Printer (NYX)
    if (printer.isInternal) {
      if (_isPrintingHardware) {
        debugPrint('AIDL Hardware is busy. Skipping overlapping shift print job.');
        return;
      }
      _isPrintingHardware = true;
      try {
        var ret = await NyxPrinter.getPrinterStatus();
        if (ret == PrinterStatus.SDK_OK) {
          // Generate ESC/POS bytes manually
          List<int> bytes = [];
          
          // Initialize printer
          bytes.addAll([0x1B, 0x40]);
          
          // Center align
          bytes.addAll([0x1B, 0x61, 0x01]);
          // Bold on
          bytes.addAll([0x1B, 0x45, 0x01]);
          // Double width/height
          bytes.addAll([0x1D, 0x21, 0x11]);
          bytes.addAll("$title\n\n".codeUnits);
          
          // Left align, Normal size, Bold off
          bytes.addAll([0x1D, 0x21, 0x00]);
          bytes.addAll([0x1B, 0x61, 0x00]);
          bytes.addAll([0x1B, 0x45, 0x00]);
          
          bytes.addAll("Date: $dateStr\n".codeUnits);
          bytes.addAll("--------------------------------\n".codeUnits);
          
          // Bold on
          bytes.addAll([0x1B, 0x45, 0x01]);
          bytes.addAll("AMOUNT: Rs ${amount.toStringAsFixed(2)}\n".codeUnits);
          // Bold off
          bytes.addAll([0x1B, 0x45, 0x00]);
          
          bytes.addAll("--------------------------------\n".codeUnits);
          
          // Center align
          bytes.addAll([0x1B, 0x61, 0x01]);
          bytes.addAll("Signature:\n\n\n\n_______________________\n\n\n\n".codeUnits);
          
          // Cut paper
          bytes.addAll([0x1D, 0x56, 0x41, 0x00]);

          await NyxPrinter.printEscposData(Uint8List.fromList(bytes));
          debugPrint('Shift Receipt Printed via NYX AIDL (ESC/POS)');
        } else {
          debugPrint('NYX printer service not available or error.');
        }
      } catch (e) {
        debugPrint('NYX printer error: $e');
      } finally {
        _isPrintingHardware = false;
      }
      return;
    }

    // 2. Bluetooth/WiFi/USB Printer
    // Generate ESC/POS bytes manually
    List<int> bytes = [];

    // Initialize printer
    bytes.addAll([0x1B, 0x40]);

    // Center align
    bytes.addAll([0x1B, 0x61, 0x01]);
    // Bold on
    bytes.addAll([0x1B, 0x45, 0x01]);
    // Double width/height
    bytes.addAll([0x1D, 0x21, 0x11]);
    bytes.addAll("$title\n\n".codeUnits);

    // Left align, Normal size, Bold off
    bytes.addAll([0x1D, 0x21, 0x00]);
    bytes.addAll([0x1B, 0x61, 0x00]);
    bytes.addAll([0x1B, 0x45, 0x00]);

    bytes.addAll("Date: $dateStr\n".codeUnits);
    bytes.addAll("--------------------------------\n".codeUnits);

    // Bold on
    bytes.addAll([0x1B, 0x45, 0x01]);
    bytes.addAll("AMOUNT: Rs ${amount.toStringAsFixed(2)}\n".codeUnits);
    // Bold off
    bytes.addAll([0x1B, 0x45, 0x00]);

    bytes.addAll("--------------------------------\n".codeUnits);

    // Center align
    bytes.addAll([0x1B, 0x61, 0x01]);
    bytes.addAll("Signature:\n\n\n\n_______________________\n\n\n\n".codeUnits);

    // Cut paper
    bytes.addAll([0x1D, 0x56, 0x41, 0x00]);

    // Not awaited so opening/closing a shift is never held up by the printer.
    unawaited(_sendToExternalPrinter(printer, bytes));
  }

  static Future<bool> printTestReceipt(SelectedPrinter? printer) async {
    if (printer == null) {
      debugPrint('No printer selected.');
      return false;
    }

    final dateStr = DateTime.now().toString().substring(0, 16);

    List<int> bytes = [];
    bytes.addAll([0x1B, 0x40]); // Init
    bytes.addAll([0x1B, 0x61, 0x01]); // Center
    bytes.addAll([0x1B, 0x45, 0x01]); // Bold
    bytes.addAll([0x1D, 0x21, 0x11]); // Double
    bytes.addAll("PRINTER TEST OK\n\n".codeUnits);
    bytes.addAll([0x1D, 0x21, 0x00]); // Normal
    bytes.addAll([0x1B, 0x45, 0x00]); // Bold off
    bytes.addAll("Date: $dateStr\n\n\n\n".codeUnits);
    bytes.addAll([0x1D, 0x56, 0x41, 0x00]); // Cut

    return _sendPrintData(printer, bytes);
  }

  /// Checks that [printer] can be reached, without printing anything.
  /// On failure returns false and [lastError] holds the reason.
  static Future<bool> checkConnection(SelectedPrinter printer) async {
    if (!printer.isInternal) {
      // Zero copies: connects and disconnects only.
      return _sendToExternalPrinter(printer, const [], copies: 0, showError: false);
    }
    lastError = null;
    try {
      final status = await NyxPrinter.getPrinterStatus().timeout(const Duration(seconds: 5));
      if (status == PrinterStatus.SDK_OK) return true;
    } catch (_) {}
    try {
      if (await _channel.invokeMethod('getAvailablePort') != null) return true;
    } catch (_) {}
    lastError = 'Built-in printer not found or not ready';
    return false;
  }

  static List<int> generateShelfLabelBytes(Product product, {bool hideCompanyName = false, bool hideMrp = false}) {
    List<int> bytes = [];
    bytes.addAll([0x1B, 0x40]); // Init
    bytes.addAll([0x1B, 0x61, 0x01]); // Center align

    // Top Store Header in small capital (Font B, Bold)
    if (!hideCompanyName) {
      bytes.addAll([0x1B, 0x4D, 0x01]); // Font B (condensed small font)
      bytes.addAll([0x1B, 0x45, 0x01]); // Bold on
      bytes.addAll("KCSUPERMARKET\n".codeUnits);
      bytes.addAll([0x1B, 0x4D, 0x00]); // Reset to Font A
      bytes.addAll([0x1B, 0x45, 0x00]); // Bold off
    }

    // Product Name
    bytes.addAll([0x1B, 0x45, 0x01]); // Bold
    bytes.addAll([0x1D, 0x21, 0x00]); // Normal size
    bytes.addAll("${product.name}\n".codeUnits);
    bytes.addAll([0x1B, 0x45, 0x00]); // Bold off
    bytes.addAll("--------------------------------\n".codeUnits);

    // Sale Rate (Prominently displayed)
    bytes.addAll([0x1B, 0x45, 0x01]); // Bold on
    bytes.addAll([0x1D, 0x21, 0x11]); // Double width & height
    bytes.addAll("Rs ${product.saleRate.toStringAsFixed(2)}\n".codeUnits);

    // MRP at bottom (Double height for readability)
    if (!hideMrp) {
      bytes.addAll([0x1D, 0x21, 0x01]); // Double height
      bytes.addAll("MRP: Rs ${product.mrp.toStringAsFixed(2)}\n".codeUnits);
    }
    bytes.addAll([0x1D, 0x21, 0x00]); // Normal size
    bytes.addAll([0x1B, 0x45, 0x00]); // Bold off
    bytes.addAll("--------------------------------\n".codeUnits);

    // Compact feed & cut for shelf rack
    bytes.addAll("\n".codeUnits);
    bytes.addAll([0x1D, 0x56, 0x41, 0x00]); // Cut
    return bytes;
  }

  static List<int> generateBarcodeAndLabelBytes(Product product, {bool hideCompanyName = false, bool hideMrp = false}) {
    List<int> bytes = [];
    bytes.addAll([0x1B, 0x40]); // Init
    bytes.addAll([0x1B, 0x61, 0x01]); // Center align

    // Top Store Header in small capital (Font B, Bold)
    if (!hideCompanyName) {
      bytes.addAll([0x1B, 0x4D, 0x01]); // Font B (condensed small font)
      bytes.addAll([0x1B, 0x45, 0x01]); // Bold on
      bytes.addAll("KCSUPERMARKET\n".codeUnits);
      bytes.addAll([0x1B, 0x4D, 0x00]); // Reset to Font A
      bytes.addAll([0x1B, 0x45, 0x00]); // Bold off
    }

    // Product Name
    bytes.addAll([0x1B, 0x45, 0x01]); // Bold
    bytes.addAll([0x1D, 0x21, 0x00]); // Normal size
    bytes.addAll("${product.name}\n".codeUnits);
    bytes.addAll([0x1B, 0x45, 0x00]); // Bold off

    // Price & MRP row (Bold, Double height)
    bytes.addAll([0x1B, 0x45, 0x01]); // Bold
    bytes.addAll([0x1D, 0x21, 0x01]); // Double height
    if (hideMrp) {
      bytes.addAll("RATE: Rs ${product.saleRate.toStringAsFixed(2)}\n\n".codeUnits);
    } else {
      bytes.addAll("RATE: Rs ${product.saleRate.toStringAsFixed(2)} (MRP: Rs ${product.mrp.toStringAsFixed(2)})\n\n".codeUnits);
    }
    bytes.addAll([0x1D, 0x21, 0x00]); // Normal size
    bytes.addAll([0x1B, 0x45, 0x00]); // Bold off

    // 1D Barcode (compact for shelf racks)
    final rawBarcode = product.barcode.isNotEmpty ? product.barcode : (product.id.length >= 8 ? product.id.substring(0, 8) : '100001');
    final cleanBarcode = rawBarcode.replaceAll(RegExp(r'[^A-Za-z0-9\-_.]'), '');

    if (cleanBarcode.isNotEmpty) {
      bytes.addAll([0x1D, 0x68, 48]); // Height = 48 dots (~6mm, compact for racks)
      bytes.addAll([0x1D, 0x77, 2]);  // Module width = 2 (sharp and readable)
      bytes.addAll([0x1D, 0x48, 0x02]); // HRI position: Below barcode
      bytes.addAll([0x1D, 0x66, 0x00]); // HRI font: Font A

      // ESC/POS CODE128 Code Set B prefix '{B'
      final code128Payload = "{B$cleanBarcode".codeUnits;
      bytes.addAll([0x1D, 0x6B, 0x49, code128Payload.length]);
      bytes.addAll(code128Payload);
      bytes.addAll("\n".codeUnits);
    }

    // Compact feed & cut for shelf rack
    bytes.addAll("\n".codeUnits);
    bytes.addAll([0x1D, 0x56, 0x41, 0x00]); // Cut
    return bytes;
  }

  static Future<bool> printShelfLabel(SelectedPrinter? printer, Product product, {int copies = 1, bool? hideCompanyName, bool? hideMrp}) async {
    final prefs = await SharedPreferences.getInstance();
    final hideCompany = hideCompanyName ?? (prefs.getBool('hide_company_name') ?? false);
    final hidePriceMrp = hideMrp ?? (prefs.getBool('hide_mrp') ?? false);
    final bytes = generateShelfLabelBytes(product, hideCompanyName: hideCompany, hideMrp: hidePriceMrp);
    return _sendPrintData(printer, bytes, copies: copies);
  }

  static Future<bool> printBarcodeAndLabel(SelectedPrinter? printer, Product product, {int copies = 1, bool? hideCompanyName, bool? hideMrp}) async {
    final prefs = await SharedPreferences.getInstance();
    final hideCompany = hideCompanyName ?? (prefs.getBool('hide_company_name') ?? false);
    final hidePriceMrp = hideMrp ?? (prefs.getBool('hide_mrp') ?? false);
    final bytes = generateBarcodeAndLabelBytes(product, hideCompanyName: hideCompany, hideMrp: hidePriceMrp);
    return _sendPrintData(printer, bytes, copies: copies);
  }

  static List<int> generateDiscountLabelBytes(Product product, {bool hideCompanyName = false, bool hideMrp = false}) {
    List<int> bytes = [];
    bytes.addAll([0x1B, 0x40]); // Init
    bytes.addAll([0x1B, 0x61, 0x01]); // Center align

    // Top Store Header in small capital (Font B, Bold)
    if (!hideCompanyName) {
      bytes.addAll([0x1B, 0x4D, 0x01]); // Font B (condensed small font)
      bytes.addAll([0x1B, 0x45, 0x01]); // Bold on
      bytes.addAll("KCSUPERMARKET\n".codeUnits);
      bytes.addAll([0x1B, 0x4D, 0x00]); // Reset to Font A
      bytes.addAll([0x1B, 0x45, 0x00]); // Bold off
    }

    final double mrp = product.mrp;
    final double sale = product.saleRate;
    final double savings = mrp - sale;
    final int discountPercent = mrp > 0 && savings > 0 ? ((savings / mrp) * 100).round() : 0;

    // Line 1: Product Name (Bold, 1 line)
    bytes.addAll([0x1B, 0x45, 0x01]); // Bold on
    bytes.addAll([0x1D, 0x21, 0x00]); // Normal size
    bytes.addAll("${product.name}\n".codeUnits);
    bytes.addAll([0x1B, 0x45, 0x00]); // Bold off
    bytes.addAll("--------------------------------\n".codeUnits);

    // Line 2: Discount - Large percentage and off in a single row
    bytes.addAll([0x1B, 0x45, 0x01]); // Bold on
    if (discountPercent > 0) {
      // Large font for the entire line (Double width & double height) - no mid-line size change to guarantee single row!
      bytes.addAll([0x1D, 0x21, 0x11]); // Double width & double height
      bytes.addAll("$discountPercent% off\n".codeUnits);
    } else if (savings > 0) {
      bytes.addAll([0x1D, 0x21, 0x11]); // Double width & height
      bytes.addAll("SAVE Rs ${savings.toStringAsFixed(0)}\n".codeUnits);
    } else {
      bytes.addAll([0x1D, 0x21, 0x11]); // Double width & height
      bytes.addAll("SPECIAL OFFER\n".codeUnits);
    }
    bytes.addAll([0x1D, 0x21, 0x00]); // Normal size
    bytes.addAll([0x1B, 0x45, 0x00]); // Bold off
    bytes.addAll("--------------------------------\n".codeUnits);

    // Line 3: Sale Rate , MRP (Bold, Double height - larger rates text)
    bytes.addAll([0x1B, 0x45, 0x01]); // Bold on
    bytes.addAll([0x1D, 0x21, 0x01]); // Double height
    if (hideMrp) {
      bytes.addAll("SALE: Rs ${sale.toStringAsFixed(2)}\n".codeUnits);
    } else {
      bytes.addAll("SALE: Rs ${sale.toStringAsFixed(2)} , MRP: Rs ${mrp.toStringAsFixed(2)}\n".codeUnits);
    }
    bytes.addAll([0x1D, 0x21, 0x00]); // Normal size
    bytes.addAll([0x1B, 0x45, 0x00]); // Bold off

    // Minimal feed & cut for shelf rack (matches standard shelf label height)
    bytes.addAll("\n".codeUnits);
    bytes.addAll([0x1D, 0x56, 0x41, 0x00]); // Cut
    return bytes;
  }

  static Future<bool> printDiscountLabel(SelectedPrinter? printer, Product product, {int copies = 1, bool? hideCompanyName, bool? hideMrp}) async {
    final prefs = await SharedPreferences.getInstance();
    final hideCompany = hideCompanyName ?? (prefs.getBool('hide_company_name') ?? false);
    final hidePriceMrp = hideMrp ?? (prefs.getBool('hide_mrp') ?? false);
    final bytes = generateDiscountLabelBytes(product, hideCompanyName: hideCompany, hideMrp: hidePriceMrp);
    return _sendPrintData(printer, bytes, copies: copies);
  }

  static List<int> generateBogoLabelBytes(Product product, {bool hideCompanyName = false, bool hideMrp = false}) {
    if (!product.isBogo) {
      return generateDiscountLabelBytes(product, hideCompanyName: hideCompanyName, hideMrp: hideMrp);
    }
    List<int> bytes = [];
    bytes.addAll([0x1B, 0x40]); // Init
    bytes.addAll([0x1B, 0x61, 0x01]); // Center align

    // Top Store Header in small capital (Font B, Bold)
    if (!hideCompanyName) {
      bytes.addAll([0x1B, 0x4D, 0x01]); // Font B (condensed small font)
      bytes.addAll([0x1B, 0x45, 0x01]); // Bold on
      bytes.addAll("KCSUPERMARKET\n".codeUnits);
      bytes.addAll([0x1B, 0x4D, 0x00]); // Reset to Font A
      bytes.addAll([0x1B, 0x45, 0x00]); // Bold off
    }

    final double mrp = product.mrp;

    // Line 1: Product Name (Bold, 1 line)
    bytes.addAll([0x1B, 0x45, 0x01]); // Bold on
    bytes.addAll([0x1D, 0x21, 0x00]); // Normal size
    bytes.addAll("${product.name}\n".codeUnits);
    bytes.addAll([0x1B, 0x45, 0x00]); // Bold off
    bytes.addAll("--------------------------------\n".codeUnits);

    // Line 2: BOGO Offer Text (Bold, Double width & height - large eye-catching offer)
    bytes.addAll([0x1B, 0x45, 0x01]); // Bold on
    bytes.addAll([0x1D, 0x21, 0x11]); // Double width & height
    bytes.addAll("BUY 1 GET 1 FREE\n".codeUnits);
    bytes.addAll([0x1D, 0x21, 0x00]); // Normal size
    bytes.addAll([0x1B, 0x45, 0x00]); // Bold off
    bytes.addAll("--------------------------------\n".codeUnits);

    // Line 3: ONLY MRP for BOGO (Strictly DO NOT show sale rate!)
    if (!hideMrp) {
      bytes.addAll([0x1B, 0x45, 0x01]); // Bold on
      bytes.addAll([0x1D, 0x21, 0x01]); // Double height
      bytes.addAll("MRP: Rs ${mrp.toStringAsFixed(2)}\n".codeUnits);
      bytes.addAll([0x1D, 0x21, 0x00]); // Normal size
      bytes.addAll([0x1B, 0x45, 0x00]); // Bold off
    }

    // Minimal feed & cut for shelf rack (matches standard shelf label height)
    bytes.addAll("\n".codeUnits);
    bytes.addAll([0x1D, 0x56, 0x41, 0x00]); // Cut
    return bytes;
  }

  static Future<bool> printBogoLabel(SelectedPrinter? printer, Product product, {int copies = 1, bool? hideCompanyName, bool? hideMrp}) async {
    if (!product.isBogo) {
      debugPrint('Cannot print BOGO label: sale rate is not half of MRP');
      return false;
    }
    final prefs = await SharedPreferences.getInstance();
    final hideCompany = hideCompanyName ?? (prefs.getBool('hide_company_name') ?? false);
    final hidePriceMrp = hideMrp ?? (prefs.getBool('hide_mrp') ?? false);
    final bytes = generateBogoLabelBytes(product, hideCompanyName: hideCompany, hideMrp: hidePriceMrp);
    return _sendPrintData(printer, bytes, copies: copies);
  }

  /// Generates ESC/POS thermal receipt bytes matching POS bill template exactly.
  /// If [isReprint] is true, shows '*** DUPLICATE REPRINT ***' in center bold at the very top.
  /// If [upi] is given, adds a QR for paying [upiAmount].
  static List<int> generateReceiptBytes(
    BillReceiptData bill, {
    bool isReprint = false,
    UpiSettings? upi,
    double upiAmount = 0,
  }) {
    final List<int> bytes = [];
    bytes.addAll([0x1B, 0x40]); // ESC @ (Initialize)
    bytes.addAll([0x1B, 0x61, 0x01]); // Center align

    // UPPER DUPLICATE REPRINT (Only if isReprint is true)
    if (isReprint) {
      bytes.addAll([0x1B, 0x45, 0x01]); // Bold on
      bytes.addAll("*** DUPLICATE REPRINT ***\n\n".codeUnits);
      bytes.addAll([0x1B, 0x45, 0x00]); // Bold off
    }

    bytes.addAll([0x1B, 0x45, 0x01]); // Bold on
    bytes.addAll([0x1D, 0x21, 0x11]); // Double width/height
    bytes.addAll("${bill.invoiceNo}\n\n".codeUnits);
    bytes.addAll([0x1D, 0x21, 0x00]); // Normal size
    bytes.addAll([0x1B, 0x45, 0x00]); // Bold off

    final dateDisplay = bill.dateStr.isNotEmpty
        ? (bill.dateStr.length > 16 ? bill.dateStr.substring(0, 16) : bill.dateStr)
        : DateTime.now().toString().substring(0, 16);

    bytes.addAll("Date: $dateDisplay\n".codeUnits);
    bytes.addAll([0x1B, 0x61, 0x00]); // Left align
    bytes.addAll("--------------------------------\n".codeUnits);

    for (var item in bill.items) {
      String nameLine = "${item.name} x${item.quantityString}";
      String priceLine = "Rs ${item.lineTotal.toStringAsFixed(2)}";
      int paddingSize = 32 - nameLine.length - priceLine.length;
      if (paddingSize < 1) paddingSize = 1;
      String padding = " " * paddingSize;
      bytes.addAll("$nameLine$padding$priceLine\n".codeUnits);
    }

    bytes.addAll("--------------------------------\n".codeUnits);

    final double subtotal = bill.subtotal;
    final double roundOff = bill.roundOff;

    if (roundOff.abs() > 0.001) {
      String subtotalTitle = "SUBTOTAL";
      String subtotalVal = "Rs ${subtotal.toStringAsFixed(2)}";
      int padSub = 32 - subtotalTitle.length - subtotalVal.length;
      bytes.addAll(
        "$subtotalTitle${" " * (padSub > 0 ? padSub : 1)}$subtotalVal\n".codeUnits,
      );

      String roundTitle = "ROUND OFF";
      String sign = roundOff > 0 ? "+" : "";
      String roundVal = "$sign${roundOff.toStringAsFixed(2)}";
      int padRound = 32 - roundTitle.length - roundVal.length;
      bytes.addAll(
        "$roundTitle${" " * (padRound > 0 ? padRound : 1)}$roundVal\n".codeUnits,
      );
    }

    bytes.addAll([0x1B, 0x45, 0x01]); // Bold on
    String totalTitle = "TOTAL";
    String totalValue = "Rs ${bill.totalAmount.toStringAsFixed(2)}";
    int pad1 = 32 - totalTitle.length - totalValue.length;
    bytes.addAll(
      "$totalTitle${" " * (pad1 > 0 ? pad1 : 1)}$totalValue\n".codeUnits,
    );
    bytes.addAll([0x1B, 0x45, 0x00]); // Bold off

    String methodTitle = "METHOD";
    String methodVal = bill.method.isNotEmpty ? bill.method : "Cash";
    int pad2 = 32 - methodTitle.length - methodVal.length;
    bytes.addAll(
      "$methodTitle${" " * (pad2 > 0 ? pad2 : 1)}$methodVal\n".codeUnits,
    );

    if (bill.changeReturned > 0) {
      for (final (title, amount) in [('CASH RECEIVED', bill.cashReceived), ('CHANGE RETURNED', bill.changeReturned)]) {
        final value = "Rs ${amount.toStringAsFixed(2)}";
        bytes.addAll("${title.padRight(32 - value.length)}$value\n".codeUnits);
      }
    }

    bytes.addAll("--------------------------------\n".codeUnits);
    bytes.addAll([0x1B, 0x61, 0x01]); // Center align
    if (upi != null && upiAmount > 0) {
      bytes.addAll([0x1B, 0x45, 0x01]); // Bold on
      bytes.addAll("SCAN & PAY Rs ${upiAmount.toStringAsFixed(2)}\n".codeUnits);
      bytes.addAll([0x1B, 0x45, 0x00]); // Bold off
      bytes.addAll(qrRasterBytes(upi.paymentUri(amount: upiAmount, note: 'Bill ${bill.invoiceNo}')));
      bytes.addAll("\n${upi.upiId}\n".codeUnits);
      bytes.addAll("--------------------------------\n".codeUnits);
    }
    bytes.addAll([0x1B, 0x45, 0x01]); // Bold on
    bytes.addAll("Thank You!\n".codeUnits);
    bytes.addAll([0x1B, 0x45, 0x00]); // Bold off
    bytes.addAll("Please visit again\n\n\n\n".codeUnits);
    bytes.addAll([0x1D, 0x56, 0x41, 0x00]); // Cut
    return bytes;
  }

  /// Prints or reprints a complete BillReceiptData object.
  /// [upiAmount] is the part of the bill paid by UPI. Reprints never carry a payment QR,
  /// so a customer can't pay the same bill twice from a duplicate.
  static Future<bool> printBillReceipt(
    SelectedPrinter? printer,
    BillReceiptData bill, {
    bool isReprint = false,
    double upiAmount = 0,
  }) async {
    List<int>? bytes;
    if (!isReprint && upiAmount > 0) {
      try {
        final upi = await UpiSettings.load();
        if (upi.isReady) bytes = generateReceiptBytes(bill, upi: upi, upiAmount: upiAmount);
      } catch (e) {
        // A QR problem must never stop the bill from printing.
        debugPrint('UPI QR skipped: $e');
      }
    }
    bytes ??= generateReceiptBytes(bill, isReprint: isReprint);
    return await _sendPrintData(printer, bytes, copies: 1);
  }

  static Future<bool> _sendPrintData(SelectedPrinter? printer, List<int> bytes, {int copies = 1}) async {
    if (printer == null) {
      debugPrint('No printer selected.');
      return false;
    }
    if (copies < 1) copies = 1;

    // 1. Internal Printer (NYX AIDL or Atpos 1008 Serial)
    if (printer.isInternal) {
      lastError = null;
      while (_isPrintingHardware) {
        await Future.delayed(const Duration(milliseconds: 200));
      }
      _isPrintingHardware = true;
      try {
        final uint8 = Uint8List.fromList(bytes);

        // Try NYX AIDL service
        try {
          var ret = await NyxPrinter.getPrinterStatus();
          if (ret == PrinterStatus.SDK_OK) {
            for (int i = 0; i < copies; i++) {
              await NyxPrinter.printEscposData(uint8);
              if (copies > 1) await Future.delayed(const Duration(milliseconds: 150));
            }
            return true;
          }
        } catch (_) {}

        // Fallback to internal native serial printer (Atpos 1008 via /dev/ttyS*)
        try {
          const nativeChannel = MethodChannel('pos_printer');
          for (int i = 0; i < copies; i++) {
            final res = await nativeChannel.invokeMethod('printBytes', {'bytes': uint8});
            if (res == true) {
              if (copies > 1) await Future.delayed(const Duration(milliseconds: 150));
            }
          }
          return true;
        } catch (e) {
          debugPrint('Internal serial printer error: $e');
          lastError = 'Built-in printer not found or not ready';
        }
      } catch (e) {
        debugPrint('Internal print error: $e');
      } finally {
        _isPrintingHardware = false;
      }
      return false;
    }

    // 2. Bluetooth/WiFi/USB Printer
    return _sendToExternalPrinter(printer, bytes, copies: copies);
  }

  /// Sends bytes to a Bluetooth, WiFi or USB printer. Never throws: on failure it returns
  /// false and [lastError] holds the reason.
  static Future<bool> _sendToExternalPrinter(SelectedPrinter printer, List<int> bytes, {int copies = 1, bool showError = true}) async {
    while (_isPrintingHardware) {
      await Future.delayed(const Duration(milliseconds: 200));
    }
    _isPrintingHardware = true;
    lastError = null;
    try {
      if (printer.type == PrinterType.network) {
        await _printNetwork(printer, bytes, copies);
      } else if (printer.type == PrinterType.bluetooth && defaultTargetPlatform == TargetPlatform.android) {
        await _printBluetoothAndroid(printer.device!.address!, bytes, copies);
      } else {
        await _printViaPlugin(printer, bytes, copies);
      }
      return true;
    } on PlatformException catch (e) {
      lastError = e.message ?? e.code;
    } catch (e) {
      lastError = e is _PrintFailure ? e.message : 'Printer error: $e';
    } finally {
      _isPrintingHardware = false;
    }
    debugPrint('Print failed: $lastError');
    if (showError && defaultTargetPlatform == TargetPlatform.android) {
      // Shown natively so a failed print is noticed on whichever screen is open.
      unawaited(_channel.invokeMethod('toast', {'message': lastError}).catchError((_) {}));
    }
    return false;
  }

  /// Uses our own native code (BluetoothPrinter.kt). The plugin returns from send()
  /// before the data has gone out, so disconnecting afterwards dropped the print and
  /// showed "Bluetooth connection lost".
  static Future<void> _printBluetoothAndroid(String address, List<int> bytes, int copies) async {
    // Granted automatically below Android 12.
    if (!await Permission.bluetoothConnect.request().isGranted) {
      throw const _PrintFailure('Bluetooth permission not granted. Allow "Nearby devices" in app settings');
    }
    // No Dart timeout: the native side enforces its own, and giving up early here
    // would release the lock while a print is still running.
    await _channel.invokeMethod('printBluetooth', {
      'address': address,
      'bytes': _repeat(bytes, copies),
    });
  }

  static Future<void> _printNetwork(SelectedPrinter printer, List<int> bytes, int copies) async {
    final ip = printer.device!.address!;
    try {
      await NetworkPrinter.send(ip, printer.port, _repeat(bytes, copies));
    } catch (e) {
      debugPrint('WiFi print error: $e');
      throw _PrintFailure('Cannot print to WiFi printer $ip. Check it is on and on the same WiFi');
    }
  }

  /// Each copy keeps its own cut command.
  static Uint8List _repeat(List<int> bytes, int copies) =>
      Uint8List.fromList([for (int i = 0; i < copies; i++) ...bytes]);

  /// USB on all platforms, and Bluetooth outside Android.
  static Future<void> _printViaPlugin(SelectedPrinter printer, List<int> bytes, int copies) async {
    final manager = PrinterManager.instance;
    final device = printer.device!;
    final type = printer.type!;
    final BasePrinterInput input = type == PrinterType.usb
        ? UsbPrinterInput(name: device.name, vendorId: device.vendorId, productId: device.productId)
        : BluetoothPrinterInput(name: device.name, address: device.address!, isBle: false, autoConnect: false);

    try {
      final connected = await manager.connect(type: type, model: input).timeout(const Duration(seconds: 8));
      if (!connected) throw const _PrintFailure('Cannot connect to printer');

      final data = Uint8List.fromList(bytes);
      for (int i = 0; i < copies; i++) {
        await manager.send(type: type, bytes: data).timeout(const Duration(seconds: 10));
        if (copies > 1) await Future.delayed(const Duration(milliseconds: 150));
      }
    } finally {
      try {
        await manager.disconnect(type: type);
      } catch (_) {}
    }
  }
}

class _PrintFailure implements Exception {
  final String message;
  const _PrintFailure(this.message);
}
