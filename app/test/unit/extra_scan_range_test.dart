import 'package:localsend_app/provider/network/extra_scan_range_provider.dart';
import 'package:test/test.dart';

void main() {
  test('previews and stores an inclusive third-octet range', () {
    final range = ExtraScanRange.tryParse('100.64.128-131')!;
    expect(range.addressRange, '100.64.128.0 – 100.64.131.255');
    expect(range.addressCount, 1024);
    expect(range.value, '100.64.128-131');
    expect(ExtraScanRange.tryParse('100.64.255-255')?.addressCount, 256);
  });

  test('rejects invalid or oversized saved ranges', () {
    for (final value in [null, '', '100.256.128-131', '100.64.131-128', '100.64.255-256', '100.64.128-144']) {
      expect(ExtraScanRange.tryParse(value), isNull, reason: '$value');
    }
  });
}
