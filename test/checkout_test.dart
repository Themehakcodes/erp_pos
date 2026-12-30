import 'package:erp_pos/models/models.dart';
import 'package:erp_pos/printer_helper.dart';
import 'package:erp_pos/screens/pos_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  (double, double, double)? result;

  Future<void> open(WidgetTester tester, double total) async {
    result = null;
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: SplitPaymentDialog(totalAmount: total, onConfirm: (c, u, r) => result = (c, u, r)),
    ));
  }

  final cash = find.byType(TextFormField).first;
  final upi = find.byType(TextFormField).last;

  Future<void> type(WidgetTester tester, Finder field, String text) async {
    await tester.enterText(field, text);
    await tester.pump();
  }

  Future<void> pay(WidgetTester tester) async {
    await tester.tap(find.text('Complete Payment').last);
    await tester.pump();
  }

  testWidgets('exact cash works as before', (tester) async {
    await open(tester, 420);
    expect(find.text('RETURN TO CUSTOMER'), findsNothing);
    await pay(tester);
    expect(result, (420.0, 0.0, 420.0));
  });

  testWidgets('extra cash shows the change; the sale stays at the bill amount', (tester) async {
    await open(tester, 420);
    await type(tester, cash, '500');
    expect(find.text('RETURN TO CUSTOMER'), findsOneWidget);
    expect(find.text('Rs 80.00'), findsOneWidget);
    await pay(tester);
    expect(result, (420.0, 0.0, 500.0));
  });

  testWidgets('cash below the bill puts the rest on UPI, as before', (tester) async {
    await open(tester, 420);
    await type(tester, cash, '200');
    await pay(tester);
    expect(result, (200.0, 220.0, 200.0));
  });

  testWidgets('fixed UPI part plus a bigger note', (tester) async {
    await open(tester, 420);
    await type(tester, upi, '200');
    await type(tester, cash, '500');
    expect(find.text('Rs 280.00'), findsOneWidget);
    await pay(tester);
    expect(result, (220.0, 200.0, 500.0));
  });

  testWidgets('cannot complete when money is missing', (tester) async {
    await open(tester, 420);
    await type(tester, upi, '200');
    await type(tester, cash, '100');
    expect(find.text('STILL TO PAY'), findsOneWidget);
    await pay(tester);
    expect(result, isNull);
  });

  testWidgets('a barcode scanned into the cash field is refused', (tester) async {
    await open(tester, 420);
    await type(tester, cash, '8901234567890');
    expect(find.text('CHECK CASH AMOUNT'), findsOneWidget);
    await pay(tester);
    expect(result, isNull);
  });

  testWidgets('full UPI, and UPI can never exceed the bill', (tester) async {
    await open(tester, 420);
    await tester.tap(find.text('Full UPI'));
    await tester.pump();
    await pay(tester);
    expect(result, (0.0, 420.0, 0.0));
    await tester.pumpWidget(const SizedBox());
    await open(tester, 420);
    await type(tester, upi, '900');
    await pay(tester);
    expect(result, (0.0, 420.0, 0.0));
  });

  testWidgets('quick note button and paise amounts', (tester) async {
    await open(tester, 99.9);
    await tester.tap(find.text('Rs 500'));
    await tester.pump();
    expect(find.text('Rs 400.10'), findsOneWidget);
    await pay(tester);
    expect(result, (99.9, 0.0, 500.0));
  });

  test('bill prints cash and change, and keeps them for reprints', () {
    final bill = BillReceiptData(
      invoiceNo: 'INV-1', dateStr: '2026-01-01 10:00', items: const [],
      totalAmount: 420, cashReceived: 500, changeReturned: 80,
    );
    final text = String.fromCharCodes(PrinterHelper.generateReceiptBytes(BillReceiptData.fromJson(bill.toJson())));
    expect(text, contains('CASH RECEIVED          Rs 500.00\n'));
    expect(text, contains('CHANGE RETURNED         Rs 80.00\n'));
    final plain = BillReceiptData.fromJson({'invoice_no': 'OLD', 'total_amount': 10, 'items': []});
    expect(String.fromCharCodes(PrinterHelper.generateReceiptBytes(plain)), isNot(contains('CHANGE')));
  });
}
