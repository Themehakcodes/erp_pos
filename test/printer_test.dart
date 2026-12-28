import 'package:erp_pos/models/models.dart';
import 'package:erp_pos/printer_helper.dart';
import 'package:erp_pos/screens/main_home.dart';
import 'package:erp_pos/screens/settings_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pos_printer_platform_image_3/flutter_pos_printer_platform_image_3.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final bluetooth = SelectedPrinter(
    device: PrinterDevice(name: 'BT Printer', address: '00:11:22:33:44:55'),
    type: PrinterType.bluetooth,
  );
  final calls = <MethodCall>[];
  bool printerOn = true;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    calls.clear();
    printerOn = true;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('pos_printer'), (call) async {
      calls.add(call);
      if (call.method == 'getAvailablePort') return '/dev/ttyS1';
      if (call.method == 'printBluetooth' && !printerOn) {
        throw PlatformException(code: 'BT_CONNECT', message: 'Cannot connect to printer');
      }
      return true;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (call) async => {Permission.bluetoothConnect.value: 1},
    );
  });

  test('WiFi printer survives save and load', () {
    final saved = SelectedPrinter(
      device: PrinterDevice(name: 'WiFi Printer', address: '192.168.1.50'),
      type: PrinterType.network,
      port: 9101,
    ).toJson();
    final loaded = SelectedPrinter.fromJson(saved);
    expect(loaded.type, PrinterType.network);
    expect(loaded.device!.address, '192.168.1.50');
    expect(loaded.port, 9101);
  });

  test('printers saved by older versions still load', () {
    final loaded = SelectedPrinter.fromJson({'name': 'P', 'address': 'A', 'type': 'bluetooth', 'isInternal': false});
    expect(loaded.type, PrinterType.bluetooth);
  });

  test('test print sends the auto-cut command last', () async {
    expect(await PrinterHelper.printTestReceipt(bluetooth), isTrue);
    final bytes = calls.single.arguments['bytes'] as Uint8List;
    expect(bytes.sublist(bytes.length - 4), [0x1D, 0x56, 0x41, 0x00]);
  });

  testWidgets('settings shows not connected, then connected after retry', (tester) async {
    printerOn = false;
    await tester.pumpWidget(MaterialApp(home: SettingsTab(currentPrinter: bluetooth, onPrinterSelected: (_) {})));
    await tester.pumpAndSettle();
    expect(find.text('Not connected'), findsOneWidget);
    expect(find.textContaining('Cannot connect to printer'), findsOneWidget);
    // Checking the connection must not print anything.
    expect(calls.where((c) => c.method == 'printBluetooth').single.arguments['bytes'], isEmpty);

    printerOn = true;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Connected successfully'), findsOneWidget);
  });

  testWidgets('picking a printer updates the same page', (tester) async {
    SelectedPrinter? picked;
    await tester.pumpWidget(MaterialApp(home: SettingsTab(currentPrinter: null, onPrinterSelected: (p) => picked = p)));
    await tester.pumpAndSettle();
    expect(find.text('No printer selected'), findsOneWidget);
    await tester.tap(find.text('Built-in Hardware Printer (NYX)'));
    // No NYX service here, so it times out and falls back to the serial port.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(picked!.isInternal, isTrue);
    expect(find.text('Connected successfully'), findsOneWidget);
  });

  testWidgets('WiFi printer dialog rejects a bad IP', (tester) async {
    await tester.pumpWidget(MaterialApp(home: SettingsTab(currentPrinter: null, onPrinterSelected: (_) {})));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Enter IP Address'), 100, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enter IP Address'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '192.168.1');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid IP address'), findsOneWidget);
  });

  testWidgets('menu button opens the sidebar', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: MainHome(openingBalance: 0)));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('Open menu'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Bill History & Reprint'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });
}
