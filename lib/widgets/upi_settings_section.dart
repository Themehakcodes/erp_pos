import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../upi_qr.dart';

/// Settings for printing a UPI payment QR on bills.
class UpiSettingsSection extends StatefulWidget {
  const UpiSettingsSection({super.key});

  @override
  State<UpiSettingsSection> createState() => _UpiSettingsSectionState();
}

class _UpiSettingsSectionState extends State<UpiSettingsSection> {
  UpiSettings _settings = const UpiSettings();

  @override
  void initState() {
    super.initState();
    UpiSettings.load().then((s) {
      if (mounted) setState(() => _settings = s);
    });
  }

  Future<void> _update(UpiSettings settings) async {
    setState(() => _settings = settings);
    await settings.save();
  }

  Future<void> _toggle(bool on) async {
    if (on && _settings.upiId.isEmpty) {
      await _edit(enable: true);
    } else {
      await _update(_settings.copyWith(enabled: on));
    }
  }

  Future<void> _edit({String? upiId, String? payeeName, bool enable = false}) async {
    String id = upiId ?? _settings.upiId;
    String name = payeeName ?? _settings.payeeName;
    final formKey = GlobalKey<FormState>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('UPI Account'),
        content: Form(
          key: formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: id,
                  autocorrect: false,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: 'UPI ID', hintText: 'name@bank'),
                  onChanged: (v) => id = v.trim(),
                  validator: (v) => UpiSettings.isValidUpiId((v ?? '').trim()) ? null : 'Enter a valid UPI ID',
                ),
                TextFormField(
                  initialValue: name,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(labelText: 'Payee / shop name'),
                  onChanged: (v) => name = v.trim(),
                  validator: (v) => (v ?? '').trim().isEmpty ? 'Enter the name on the account' : null,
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
    if (confirmed == true && mounted) {
      await _update(_settings.copyWith(upiId: id, payeeName: name, enabled: enable ? true : null));
    }
  }

  Future<void> _scan() async {
    final result = await Navigator.push<({String upiId, String payeeName})>(
      context,
      MaterialPageRoute(builder: (_) => const _UpiQrScannerPage()),
    );
    // Shown for confirmation rather than saved directly: this decides where money goes.
    if (result != null && mounted) {
      await _edit(upiId: result.upiId, payeeName: result.payeeName, enable: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasAccount = _settings.upiId.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text('UPI QR ON BILL', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.purple.shade700)),
        ),
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: const Text('Print UPI QR on bills', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
          subtitle: const Text('UPI bills get a QR with the exact amount filled in', style: TextStyle(fontSize: 12)),
          value: _settings.enabled,
          activeThumbColor: Colors.purple.shade700,
          onChanged: _toggle,
        ),
        if (hasAccount)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: const Icon(Icons.account_balance, color: Colors.purple),
            title: Text(_settings.payeeName, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(_settings.upiId),
          ),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _scan,
              icon: const Icon(Icons.qr_code_scanner, size: 18),
              label: const Text('Scan My QR'),
            ),
            OutlinedButton.icon(
              onPressed: _edit,
              icon: const Icon(Icons.edit, size: 18),
              label: Text(hasAccount ? 'Change UPI ID' : 'Enter UPI ID'),
            ),
          ],
        ),
        if (hasAccount) ...[
          const SizedBox(height: 8),
          Center(child: QrImageView(data: _settings.paymentUri(), size: 150, backgroundColor: Colors.white)),
          Text(
            'Scan this with a UPI app to check the money goes to your account',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
        ],
      ],
    );
  }
}

class _UpiQrScannerPage extends StatefulWidget {
  const _UpiQrScannerPage();

  @override
  State<_UpiQrScannerPage> createState() => _UpiQrScannerPageState();
}

class _UpiQrScannerPageState extends State<_UpiQrScannerPage> {
  bool _done = false;
  bool _wrongQr = false;

  void _onDetect(BarcodeCapture capture) {
    if (_done || !mounted) return;
    for (final code in capture.barcodes) {
      final result = UpiSettings.parseQr(code.rawValue ?? '');
      if (result != null) {
        _done = true;
        Navigator.pop(context, result);
        return;
      }
    }
    if (capture.barcodes.isNotEmpty && !_wrongQr) setState(() => _wrongQr = true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan your UPI QR')),
      body: Column(
        children: [
          Expanded(
            child: MobileScanner(
              onDetect: _onDetect,
              errorBuilder: (context, error, child) => const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Camera not available. Allow camera permission in app settings, or enter the UPI ID by hand.',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(_wrongQr ? 'That is not a UPI payment QR. Try your shop QR.' : 'Point the camera at your shop\'s UPI QR'),
          ),
        ],
      ),
    );
  }
}
