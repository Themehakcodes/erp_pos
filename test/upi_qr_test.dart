import 'dart:io';

import 'package:erp_pos/models/models.dart';
import 'package:erp_pos/printer_helper.dart';
import 'package:erp_pos/upi_qr.dart';
import 'package:erp_pos/widgets/upi_settings_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pos_printer_platform_image_3/flutter_pos_printer_platform_image_3.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const upi = UpiSettings(enabled: true, upiId: 'shop.test@bank', payeeName: 'TEST SHOP');
  final bill = BillReceiptData(
    invoiceNo: 'INV-1',
    dateStr: '2026-01-01 10:00',
    items: [BillReceiptItem(name: 'Tea', quantity: 1, price: 120.5, lineTotal: 120.5)],
    totalAmount: 120.5,
    method: 'UPI',
  );
  final printer = SelectedPrinter(
    device: PrinterDevice(name: 'BT', address: '00:11:22:33:44:55'),
    type: PrinterType.bluetooth,
  );

  Future<String> printed({bool enabled = true, double upiAmount = 0, bool isReprint = false}) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({
      'upi_qr_enabled': enabled,
      'upi_id': upi.upiId,
      'upi_payee_name': upi.payeeName,
    });
    late Uint8List bytes;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('pos_printer'), (call) async {
      bytes = call.arguments['bytes'];
      return true;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (call) async => {Permission.bluetoothConnect.value: 1},
    );
    expect(await PrinterHelper.printBillReceipt(printer, bill, upiAmount: upiAmount, isReprint: isReprint), isTrue);
    expect(bytes.sublist(bytes.length - 4), [0x1D, 0x56, 0x41, 0x00]);
    return String.fromCharCodes(bytes);
  }

  test('payment link has the exact amount', () {
    expect(
      upi.paymentUri(amount: 120.5, note: 'Bill INV-1'),
      'upi://pay?pa=shop.test@bank&pn=TEST%20SHOP&am=120.50&cu=INR&tn=Bill%20INV-1',
    );
  });

  test('reads UPI ID and name from a shop QR, rejects other codes', () {
    final r = UpiSettings.parseQr('upi://pay?pa=1234.shop@bank&pn=K%20SHOP&am=0')!;
    expect(r.upiId, '1234.shop@bank');
    expect(r.payeeName, 'K SHOP');
    expect(UpiSettings.parseQr('https://example.com'), isNull);
    expect(UpiSettings.parseQr('8901234567890'), isNull);
    expect(UpiSettings.parseQr('upi://pay?pn=NoId'), isNull);
  });

  test('QR amount is the UPI share only', () async {
    expect(await printed(upiAmount: 50), contains('SCAN & PAY Rs 50.00'));
  });

  test('no QR for cash, when switched off, or on reprints', () async {
    expect(await printed(), isNot(contains('SCAN & PAY')));
    expect(await printed(enabled: false, upiAmount: 120.5), isNot(contains('SCAN & PAY')));
    expect(await printed(upiAmount: 120.5, isReprint: true), isNot(contains('SCAN & PAY')));
  });

  test('QR image has a valid size and fits 58mm paper', () {
    final bytes = qrRasterBytes(upi.paymentUri(amount: 99999.99, note: 'Bill INV-2026-000123'));
    final width = bytes[4] + bytes[5] * 256, height = bytes[6] + bytes[7] * 256;
    expect(bytes.length, 8 + width * height);
    expect(width * 8, lessThanOrEqualTo(384));
    // Lets the image be decoded by an external QR reader.
    final out = Platform.environment['QR_OUT'];
    if (out != null) File(out).writeAsBytesSync(bytes);
  });

  testWidgets('switching on asks for the UPI ID, and it can be changed', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: UpiSettingsSection()))));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'wrong');
    await tester.enterText(find.byType(TextFormField).last, 'MY SHOP');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid UPI ID'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'my.shop@bank');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final saved = await UpiSettings.load();
    expect(saved.isReady, isTrue);
    expect(saved.upiId, 'my.shop@bank');
    expect(find.text('Change UPI ID'), findsOneWidget);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect((await UpiSettings.load()).isReady, isFalse);
  });
}
