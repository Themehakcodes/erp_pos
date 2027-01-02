import 'package:uuid/uuid.dart';

/// One ID per bill, sent to the server as terminal_bill_ref (and client_sale_id
/// for older servers). Pressing Pay again for the same cart, after an error or a
/// timeout, reuses the ID, so the server returns the bill it already saved
/// instead of saving a second one. Any change to the cart, and a finished bill,
/// start a new ID.
class BillRef {
  BillRef([String Function()? newId]) : _newId = newId ?? (() => const Uuid().v4());

  final String Function() _newId;
  String? _ref;

  /// The ID for the cart as it is now (made on first use).
  String get current => _ref ??= _newId();

  /// The cart changed or the bill is finished: the next bill gets a new ID.
  void reset() => _ref = null;
}
