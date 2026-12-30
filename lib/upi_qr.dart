import 'package:qr/qr.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// UPI account that customers pay to, set per device in Settings.
class UpiSettings {
  final bool enabled;
  final String upiId;
  final String payeeName;

  const UpiSettings({this.enabled = false, this.upiId = '', this.payeeName = ''});

  bool get isReady => enabled && isValidUpiId(upiId);

  static final _upiIdPattern = RegExp(r'^[A-Za-z0-9._-]{2,256}@[A-Za-z][A-Za-z0-9.-]{1,64}$');
  static bool isValidUpiId(String value) => _upiIdPattern.hasMatch(value);

  static Future<UpiSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    return UpiSettings(
      enabled: prefs.getBool('upi_qr_enabled') ?? false,
      upiId: prefs.getString('upi_id') ?? '',
      payeeName: prefs.getString('upi_payee_name') ?? '',
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('upi_qr_enabled', enabled);
    await prefs.setString('upi_id', upiId);
    await prefs.setString('upi_payee_name', payeeName);
  }

  UpiSettings copyWith({bool? enabled, String? upiId, String? payeeName}) => UpiSettings(
        enabled: enabled ?? this.enabled,
        upiId: upiId ?? this.upiId,
        payeeName: payeeName ?? this.payeeName,
      );

  /// Reads the UPI ID and name out of a scanned payment QR. Null if it isn't one.
  static ({String upiId, String payeeName})? parseQr(String raw) {
    try {
      final uri = Uri.parse(raw.trim());
      if (uri.scheme != 'upi') return null;
      final upiId = (uri.queryParameters['pa'] ?? '').trim();
      if (!isValidUpiId(upiId)) return null;
      return (upiId: upiId, payeeName: (uri.queryParameters['pn'] ?? '').trim());
    } catch (_) {
      return null;
    }
  }

  /// UPI payment link. With an [amount], the customer's app opens with it filled in.
  String paymentUri({double? amount, String note = ''}) => [
        'upi://pay?pa=$upiId',
        'pn=${Uri.encodeComponent(payeeName.isEmpty ? upiId : payeeName)}',
        if (amount != null) 'am=${amount.toStringAsFixed(2)}',
        'cu=INR',
        if (note.isNotEmpty) 'tn=${Uri.encodeComponent(note)}',
      ].join('&');
}

/// QR code as an ESC/POS raster image (GS v 0). Sent as an image because many low-cost
/// printers do not support the native QR command.
List<int> qrRasterBytes(String data, {int maxWidthDots = 344}) {
  const quietZone = 4;
  final image = QrImage(QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M));
  final modules = image.moduleCount + quietZone * 2;
  final scale = (maxWidthDots ~/ modules).clamp(1, 8);
  final size = modules * scale;
  final widthBytes = (size + 7) ~/ 8;

  final bytes = <int>[
    0x1D, 0x76, 0x30, 0x00, //
    widthBytes & 0xFF, widthBytes >> 8, size & 0xFF, size >> 8,
  ];
  for (int row = 0; row < modules; row++) {
    final line = List<int>.filled(widthBytes, 0);
    for (int x = 0; x < size; x++) {
      final r = row - quietZone, c = x ~/ scale - quietZone;
      final inside = r >= 0 && c >= 0 && r < image.moduleCount && c < image.moduleCount;
      if (inside && image.isDark(r, c)) line[x >> 3] |= 0x80 >> (x & 7);
    }
    for (int i = 0; i < scale; i++) {
      bytes.addAll(line);
    }
  }
  return bytes;
}
