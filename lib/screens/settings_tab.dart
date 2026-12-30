import 'package:flutter/material.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_pos_printer_platform_image_3/flutter_pos_printer_platform_image_3.dart';
import 'dart:async';
import '../api_service.dart';
import '../models/models.dart';
import '../network_printer.dart';
import '../printer_helper.dart';
import '../widgets/upi_settings_section.dart';

class SettingsTab extends StatefulWidget {
  final SelectedPrinter? currentPrinter;
  final Function(SelectedPrinter?) onPrinterSelected;

  const SettingsTab({
    super.key,
    required this.currentPrinter,
    required this.onPrinterSelected,
  });

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  final List<PrinterDevice> _usbPrinters = [];
  final List<PrinterDevice> _btPrinters = [];
  bool _isScanning = false;

  // This page is a separate route, so it is not rebuilt when the parent's printer changes.
  SelectedPrinter? _currentPrinter;
  bool _isChecking = false;
  bool? _isConnected; // null = not checked yet
  String _connectionError = '';
  int _checkId = 0;
  List<String> _wifiPrinters = [];
  bool _isScanningWifi = false;
  bool _wifiScanned = false;
  String? _deviceId;
  StreamSubscription? _usbSubscription;
  StreamSubscription? _btSubscription;
  bool _isTesting = false;
  String _testResult = '';

  bool _hideMrp = false;
  bool _hideCompanyName = false;

  @override
  void initState() {
    super.initState();
    _loadDeviceId();
    _loadPreferences();
    _currentPrinter = widget.currentPrinter;
    _checkConnection();
  }

  void _selectPrinter(SelectedPrinter printer) {
    widget.onPrinterSelected(printer);
    setState(() {
      _currentPrinter = printer;
      _testResult = '';
    });
    _checkConnection();
  }

  Future<void> _checkConnection() async {
    final printer = _currentPrinter;
    if (printer == null) return;
    final id = ++_checkId;
    setState(() {
      _isChecking = true;
      _isConnected = null;
    });
    final ok = await PrinterHelper.checkConnection(printer);
    final error = PrinterHelper.lastError ?? 'Printer not reachable';
    // Ignore the result if another printer was picked meanwhile.
    if (!mounted || id != _checkId) return;
    setState(() {
      _isChecking = false;
      _isConnected = ok;
      _connectionError = error;
    });
  }

  Widget _buildConnectionStatus() {
    final printer = _currentPrinter;
    final MaterialColor color;
    final IconData icon;
    final String title;
    String detail = printer == null
        ? 'Choose a printer from the list below'
        : printer.isInternal
            ? 'Built-in printer'
            : [printer.device?.name, printer.device?.address].where((v) => v != null && v.isNotEmpty).join('  •  ');
    if (printer == null) {
      (color, icon, title) = (Colors.blueGrey, Icons.print_disabled, 'No printer selected');
    } else if (_isChecking) {
      (color, icon, title) = (Colors.blue, Icons.sync, 'Checking connection...');
    } else if (_isConnected == true) {
      (color, icon, title) = (Colors.green, Icons.check_circle, 'Connected successfully');
    } else {
      (color, icon, title) = (Colors.red, Icons.error, 'Not connected');
      detail = '$detail\n$_connectionError';
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        color: color.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.shade300),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          leading: _isChecking
              ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3))
              : Icon(icon, color: color.shade700, size: 28),
          title: Text(title, style: TextStyle(fontWeight: FontWeight.bold, color: color.shade800)),
          subtitle: Text(detail),
          trailing: printer == null || _isChecking
              ? null
              : TextButton(onPressed: _checkConnection, child: Text(_isConnected == true ? 'Check' : 'Retry')),
        ),
      ),
    );
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _hideMrp = prefs.getBool('hide_mrp') ?? false;
        _hideCompanyName = prefs.getBool('hide_company_name') ?? false;
      });
    }
  }

  Future<void> _setHideMrp(bool val) async {
    setState(() => _hideMrp = val);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('hide_mrp', val);
  }

  Future<void> _setHideCompanyName(bool val) async {
    setState(() => _hideCompanyName = val);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('hide_company_name', val);
  }

  Future<void> _loadDeviceId() async {
    final id = await ApiService().getDeviceIdentifier();
    setState(() => _deviceId = id);
  }

  void _scanPrinters() {
    if (_isScanning) return;

    setState(() {
      _usbPrinters.clear();
      _btPrinters.clear();
      _isScanning = true;
    });

    var printerManager = PrinterManager.instance;

    _usbSubscription = printerManager
        .discovery(type: PrinterType.usb, isBle: false)
        .listen((device) {
      if (mounted && !_usbPrinters.any((p) => p.name == device.name)) {
        setState(() => _usbPrinters.add(device));
      }
    });

    _btSubscription = printerManager
        .discovery(type: PrinterType.bluetooth, isBle: false)
        .listen((device) {
      if (mounted && !_btPrinters.any((p) => p.address == device.address)) {
        setState(() => _btPrinters.add(device));
      }
    });

    // Stop after 5 seconds and cancel streams to prevent lag
    Future.delayed(const Duration(seconds: 5), () {
      if (mounted) {
        _usbSubscription?.cancel();
        _btSubscription?.cancel();
        setState(() => _isScanning = false);
      }
    });
  }

  Future<void> _scanWifiPrinters() async {
    setState(() => _isScanningWifi = true);
    List<String> found = [];
    try {
      found = await NetworkPrinter.discover();
    } catch (e) {
      debugPrint('WiFi printer scan failed: $e');
    }
    if (!mounted) return;
    setState(() {
      _wifiPrinters = found;
      _isScanningWifi = false;
      _wifiScanned = true;
    });
  }

  void _selectWifiPrinter(String ip, int port) {
    _selectPrinter(SelectedPrinter(
      device: PrinterDevice(name: 'WiFi Printer', address: ip),
      type: PrinterType.network,
      port: port,
    ));
  }

  Future<void> _showWifiPrinterDialog() async {
    final current = _currentPrinter?.type == PrinterType.network ? _currentPrinter : null;
    String ip = current?.device?.address ?? '';
    String port = '${current?.port ?? NetworkPrinter.defaultPort}';
    final formKey = GlobalKey<FormState>();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('WiFi Printer'),
        content: Form(
          key: formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: ip,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Printer IP address', hintText: '192.168.1.100'),
                  onChanged: (v) => ip = v.trim(),
                  validator: (v) => NetworkPrinter.isValidIp((v ?? '').trim()) ? null : 'Enter a valid IP address',
                ),
                TextFormField(
                  initialValue: port,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Port', helperText: 'Usually 9100'),
                  onChanged: (v) => port = v.trim(),
                  validator: (v) {
                    final n = int.tryParse((v ?? '').trim());
                    return n != null && n > 0 && n <= 65535 ? null : 'Enter a valid port';
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              if (formKey.currentState!.validate()) Navigator.pop(context, true);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) _selectWifiPrinter(ip, int.parse(port));
  }

  Future<void> _testSelectedPrinter() async {
    if (_currentPrinter == null) {
      setState(() => _testResult = '❌ No printer selected');
      return;
    }
    setState(() { _isTesting = true; _testResult = ''; });
    try {
      bool success = await PrinterHelper.printTestReceipt(_currentPrinter);
      if (!mounted) return;
      if (success) {
        setState(() {
          _testResult = '✅ Test Print OK!';
          _isConnected = true;
        });
      } else {
        setState(() => _testResult = '❌ ${PrinterHelper.lastError ?? 'Printer busy or error'}');
      }
    } catch (e) {
      if (mounted) setState(() => _testResult = '❌ $e');
    } finally {
      if (mounted) setState(() => _isTesting = false);
    }
  }

  @override
  void dispose() {
    _usbSubscription?.cancel();
    _btSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey.shade100,
      appBar: AppBar(
        title: const Text('Settings', style: TextStyle(fontWeight: FontWeight.w600)),
        centerTitle: false,
        elevation: 0,
        backgroundColor: Colors.white,
        foregroundColor: Colors.black87,
        actions: [
          IconButton(
            icon: _isScanning
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh),
            onPressed: _scanPrinters,
            tooltip: 'Rescan Printers',
          ),
        ],
      ),
      body: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 600),
          margin: const EdgeInsets.all(16.0),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            boxShadow: const [BoxShadow(color: Color(0x0D000000), blurRadius: 10, offset: Offset(0, 5))],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.all(16.0),
                  child: Text('Printer Settings', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(12),
                    children: [
  
                      _buildConnectionStatus(),
  
                      // --- TEST SELECTED PRINTER ---
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: ElevatedButton.icon(
                                icon: _isTesting
                                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                    : const Icon(Icons.receipt, size: 16),
                                label: Text(_isTesting ? 'Printing Test...' : 'Test Selected Printer'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.blue.shade700,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                onPressed: _isTesting ? null : _testSelectedPrinter,
                              ),
                            ),
                            if (_testResult.isNotEmpty) ...[
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(_testResult, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _testResult.startsWith('✅') ? Colors.green.shade800 : Colors.red.shade800)),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const Divider(height: 20),
                      
                      // --- INTERNAL PRINTER (Atpos 1008 built-in) ---
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text('INTERNAL PRINTER', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.green.shade700)),
                      ),
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                          color: _currentPrinter?.isInternal == true ? Colors.green.shade50 : Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: _currentPrinter?.isInternal == true ? Colors.green.shade300 : Colors.grey.shade300),
                        ),
                        child: Material(
                          type: MaterialType.transparency,
                          child: ListTile(
                            leading: Icon(Icons.print, color: _currentPrinter?.isInternal == true ? Colors.green.shade700 : Colors.grey),
                            title: const Text('Built-in Hardware Printer (NYX)'),
                            subtitle: const Text('Uses background NYX service'),
                            trailing: _currentPrinter?.isInternal == true ? const Icon(Icons.check_circle, color: Colors.green) : null,
                            onTap: () => _selectPrinter(SelectedPrinter(isInternal: true)),
                          ),
                        ),
                      ),
                      const Divider(height: 20),
                      
                      // --- BLUETOOTH PRINTERS ---
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text('BLUETOOTH DEVICES', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.indigo.shade700)),
                      ),
                      if (_btPrinters.isEmpty && !_isScanning && (_currentPrinter?.type != PrinterType.bluetooth))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text('No Bluetooth printers found. Tap refresh to scan.', style: TextStyle(color: Colors.grey.shade600)),
                        ),
                      
                      // Always show the explicitly saved Bluetooth printer if it exists
                      if (_currentPrinter?.type == PrinterType.bluetooth && _currentPrinter?.device != null)
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                          leading: const Icon(Icons.bluetooth_connected, color: Colors.indigo),
                          title: Text(_currentPrinter!.device!.name.isNotEmpty ? _currentPrinter!.device!.name : 'Saved Bluetooth Device'),
                          subtitle: Text('${_currentPrinter!.device!.address} (Saved)'),
                          trailing: const Icon(Icons.check_circle, color: Colors.indigo),
                          onTap: () => _selectPrinter(_currentPrinter!),
                        ),
  
                      // Show other scanned printers, filtering out the saved one to avoid duplicates
                      ..._btPrinters.where((d) => d.address != _currentPrinter?.device?.address).map((device) {
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                          leading: const Icon(Icons.bluetooth, color: Colors.grey),
                          title: Text(device.name.isNotEmpty ? device.name : 'Unknown Device'),
                          subtitle: Text(device.address ?? ''),
                          onTap: () => _selectPrinter(SelectedPrinter(device: device, type: PrinterType.bluetooth)),
                        );
                      }),
  
                      const Divider(height: 20),
  
                      // --- WIFI PRINTERS ---
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text('WIFI / LAN PRINTERS', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.teal.shade700)),
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _isScanningWifi ? null : _scanWifiPrinters,
                            icon: _isScanningWifi
                                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Icons.wifi_find, size: 18),
                            label: Text(_isScanningWifi ? 'Searching...' : 'Find WiFi Printers'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _showWifiPrinterDialog,
                            icon: const Icon(Icons.edit, size: 18),
                            label: const Text('Enter IP Address'),
                          ),
                        ],
                      ),
                      if (_wifiScanned && !_isScanningWifi && _wifiPrinters.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4, bottom: 8),
                          child: Text('No WiFi printers found. Check the printer is on the same WiFi, or enter its IP address.', style: TextStyle(color: Colors.grey.shade600)),
                        ),
                      if (_currentPrinter?.type == PrinterType.network && _currentPrinter?.device != null)
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                          leading: const Icon(Icons.wifi, color: Colors.teal),
                          title: Text(_currentPrinter!.device!.name),
                          subtitle: Text('${_currentPrinter!.device!.address}:${_currentPrinter!.port} (Saved)'),
                          trailing: const Icon(Icons.check_circle, color: Colors.teal),
                          onTap: _showWifiPrinterDialog,
                        ),
                      ..._wifiPrinters.where((ip) => ip != _currentPrinter?.device?.address).map((ip) {
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                          leading: const Icon(Icons.wifi, color: Colors.grey),
                          title: const Text('WiFi Printer'),
                          subtitle: Text(ip),
                          onTap: () => _selectWifiPrinter(ip, NetworkPrinter.defaultPort),
                        );
                      }),
  
                      const Divider(height: 20),
  
                      // --- USB PRINTERS ---
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text('USB DEVICES', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.blue.shade700)),
                      ),
                      if (_usbPrinters.isEmpty && !_isScanning && (_currentPrinter?.type != PrinterType.usb))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text('No USB printers found.', style: TextStyle(color: Colors.grey.shade600)),
                        ),
                        
                      // Always show the explicitly saved USB printer if it exists
                      if (_currentPrinter?.type == PrinterType.usb && _currentPrinter?.device != null)
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                          leading: const Icon(Icons.usb, color: Colors.blue),
                          title: Text(_currentPrinter!.device!.name.isNotEmpty ? _currentPrinter!.device!.name : 'Saved USB Device'),
                          subtitle: Text('Vendor: ${_currentPrinter!.device!.vendorId}  Product: ${_currentPrinter!.device!.productId} (Saved)'),
                          trailing: const Icon(Icons.check_circle, color: Colors.blue),
                          onTap: () => _selectPrinter(_currentPrinter!),
                        ),
  
                      // Show other scanned printers, filtering out the saved one to avoid duplicates
                      ..._usbPrinters.where((d) => d.name != _currentPrinter?.device?.name).map((device) {
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                          leading: const Icon(Icons.usb, color: Colors.grey),
                          title: Text(device.name.isNotEmpty ? device.name : 'Unknown USB'),
                          subtitle: Text('Vendor: ${device.vendorId}  Product: ${device.productId}'),
                          onTap: () => _selectPrinter(SelectedPrinter(device: device, type: PrinterType.usb)),
                        );
                      }),
  
                      const Divider(height: 24),
  
                      const UpiSettingsSection(),

                      const Divider(height: 24),

                      // --- LABEL PRINTING PREFERENCES ---
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text('LABEL PRINTING PREFERENCES', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.blueGrey.shade700)),
                      ),
                      SwitchListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                        title: const Text('Hide MRP on Labels', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                        subtitle: const Text('Do not show or print MRP on barcodes and labels', style: TextStyle(fontSize: 12)),
                        value: _hideMrp,
                        activeThumbColor: Colors.blue.shade700,
                        onChanged: _setHideMrp,
                      ),
                      SwitchListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                        title: const Text('Hide Company Name on Labels', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                        subtitle: const Text('Do not show or print company name ("KCSUPERMARKET") on labels', style: TextStyle(fontSize: 12)),
                        value: _hideCompanyName,
                        activeThumbColor: Colors.blue.shade700,
                        onChanged: _setHideCompanyName,
                      ),
  
                      const Divider(height: 24),
  
                      // --- APP & DEVICE INFORMATION ---
                      Text('APP & DEVICE INFORMATION', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.blueGrey.shade700)),
                      const SizedBox(height: 6),
                      Text('App Version: 1.0.7 (Build 11)', style: TextStyle(color: Colors.grey.shade800, fontSize: 13, fontWeight: FontWeight.w600)),
                      if (_deviceId != null) ...[
                        const SizedBox(height: 4),
                        SelectableText('Device ID: $_deviceId', style: TextStyle(color: Colors.grey.shade700, fontSize: 13)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
