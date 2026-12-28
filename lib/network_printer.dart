import 'dart:async';
import 'dart:io';

/// Raw ESC/POS printing to a WiFi/LAN printer over TCP (normally port 9100).
class NetworkPrinter {
  static const int defaultPort = 9100;

  static bool isValidIp(String value) =>
      InternetAddress.tryParse(value)?.type == InternetAddressType.IPv4;

  /// Throws if the data could not be handed over to the printer.
  static Future<void> send(String ip, int port, List<int> bytes) async {
    final socket = await _connect(ip, port);
    // Read and ignore anything the printer sends back: closing with unread data resets
    // the connection, which can make the printer drop the end of the job (and the cut).
    socket.listen((_) {}, onError: (_) {}, cancelOnError: false);
    unawaited(socket.done.then((_) {}, onError: (_) {}));
    try {
      socket.add(bytes);
      await socket.flush().timeout(const Duration(seconds: 20));
      // Some print servers stop as soon as the sender disconnects.
      await Future.delayed(const Duration(milliseconds: 500));
      await socket.close().timeout(const Duration(seconds: 3), onTimeout: () {});
    } finally {
      socket.destroy();
    }
  }

  static Future<Socket> _connect(String ip, int port) async {
    final elapsed = Stopwatch()..start();
    while (true) {
      try {
        return await Socket.connect(ip, port, timeout: const Duration(seconds: 5));
      } on SocketException {
        // Most printers take one connection at a time, so another till may be printing.
        if (elapsed.elapsed > const Duration(seconds: 4)) rethrow;
        await Future.delayed(const Duration(milliseconds: 700));
      }
    }
  }

  /// Finds devices on the local network (/24) that accept connections on [port].
  static Future<List<String>> discover({int port = defaultPort}) async {
    final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
    final ownIps = {
      for (final i in interfaces)
        for (final a in i.addresses)
          if (_isPrivate(a.rawAddress)) a.address,
    };
    final subnets = {for (final ip in ownIps) ip.substring(0, ip.lastIndexOf('.'))};
    final candidates = [
      for (final subnet in subnets)
        for (int host = 1; host < 255; host++)
          if (!ownIps.contains('$subnet.$host')) '$subnet.$host',
    ];

    final found = <String>[];
    const batchSize = 64;
    for (int i = 0; i < candidates.length; i += batchSize) {
      await Future.wait(candidates.skip(i).take(batchSize).map((ip) async {
        try {
          final socket = await Socket.connect(ip, port, timeout: const Duration(milliseconds: 1000));
          socket.destroy();
          found.add(ip);
        } catch (_) {
          // Nothing listening here.
        }
      }));
    }
    return found;
  }

  static bool _isPrivate(List<int> ip) =>
      ip[0] == 10 || (ip[0] == 172 && ip[1] >= 16 && ip[1] <= 31) || (ip[0] == 192 && ip[1] == 168);
}
