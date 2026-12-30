import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/util/private_pair.dart';

void main() {
  final seed = base64Url.encode(List<int>.generate(32, (i) => i)).replaceAll('=', '');
  final pair = PrivatePair.parse('LSP1:$seed')!;
  final self = 'A' * 64;
  final peer = (ip: '100.64.145.23', port: 53317, fp: 'B' * 64);
  const now = 1800000000;
  final raw = pair.announce(peer, now);

  test('QR accepts only a canonical 32-byte code', () {
    expect(PrivatePair.parse(seed)!.token, pair.token);
    expect(pair.token, hasLength(64));
    expect(raw.contains(pair.token), isFalse);
    expect(raw.contains(seed), isFalse);
    for (final invalid in [null, '', 'abc', 'Z' * 43, 'LSP2:$seed', 'https://example.org/$seed']) {
      expect(PrivatePair.parse(invalid), isNull);
    }
  });

  test('accept a signed peer with a different third octet, reject self and stale live announcements', () {
    expect(pair.verify(raw, self, now), peer);
    expect(pair.verify(raw, peer.fp, now), isNull);
    expect(pair.verify(raw, self, now + 151), isNull);
    expect(pair.verify(raw, self, now - 151), isNull);
    expect(pair.verify(raw, self, now + 600, cached: true), peer);
    expect(pair.verify(raw, self, now + 86401, cached: true), isNull);
  });

  test('reject a modified record and a record signed by a different pair', () {
    for (final modified in [
      raw.replaceFirst('145.23', '146.24'),
      raw.replaceFirst('53317', '53318'),
      raw.replaceFirst(peer.fp, 'C' * 64),
      raw.replaceFirst('$now', '${now + 10}'),
      '',
      '{}',
      'null',
      '[1]',
      'x' * 513,
    ]) {
      expect(pair.verify(modified, self, now), isNull);
    }
    expect(PrivatePair.parse('A' * 43)!.verify(raw, self, now), isNull);
  });

  test('even signed records cannot select arbitrary networks or privileged ports', () {
    for (final ip in ['127.0.0.1', '100.128.1.2', '100.64.3.256', '100.64.00.1', '100.64.2.3:443', '100.64.1.3/24', '::1']) {
      final signed = pair.announce((ip: ip, port: peer.port, fp: peer.fp), now);
      expect(pair.verify(signed, self, now), isNull);
    }
    for (final port in [0, 22, 443, 65536]) {
      expect(pair.verify(pair.announce((ip: peer.ip, port: port, fp: peer.fp), now), self, now), isNull);
    }
  });
}
