import 'package:erp_pos/bill_ref.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the same cart keeps its ID until it changes', () {
    var n = 0;
    final ref = BillRef(() => 'id-${++n}');
    expect(ref.current, 'id-1');
    expect(ref.current, 'id-1', reason: 'a retry must reuse the ID');
    ref.reset();
    expect(ref.current, 'id-2', reason: 'a changed cart gets a new ID');
    expect(ref.current, 'id-2');
  });

  test('real IDs are UUIDs the server accepts', () {
    final a = BillRef().current;
    final b = BillRef().current;
    expect(a, isNot(b));
    // Server rule: 1 to 64 of letters, digits . _ : -
    expect(RegExp(r'^[A-Za-z0-9._:-]{1,64}$').hasMatch(a), isTrue);
    expect(a.length, 36);
  });
}
