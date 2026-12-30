import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:localsend_app/util/discovery_policy.dart';

typedef PairEndpoint = ({String ip, int port, String fp});

/// Only the room token leaves this device. A directory cannot sign a new
/// endpoint with the token, or replace the certificate used for local TLS.
class PrivatePair {
  final String code;
  PrivatePair._(this.code);

  static PrivatePair? parse(String? input) {
    if (input == null) return null;
    final value = input.trim().replaceFirst(RegExp('^LSP1:'), '');
    if (value.length != 43 || !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(value)) return null;
    try {
      if (base64Url.encode(base64Url.decode('$value=')) != '$value=') return null;
    } on FormatException {
      return null;
    }
    return PrivatePair._(value);
  }

  String get token => sha256.convert(utf8.encode('localsend-room-v1|$code')).toString();

  static bool allowed(String ip) => DiscoveryPolicy.local(ip);

  Digest _sign(PairEndpoint peer, int ts) =>
      Hmac(sha256, base64Url.decode('$code=')).convert(utf8.encode('localsend-peer-v1|${peer.ip}|${peer.port}|${peer.fp}|$ts'));

  String announce(PairEndpoint self, int ts) => jsonEncode({
    'ip': self.ip,
    'port': self.port,
    'fp': self.fp,
    'ts': ts,
    'mac': _sign(self, ts).toString(),
  });

  PairEndpoint? verify(String raw, String self, int now, {bool cached = false}) {
    if (raw.length > 512) return null;
    try {
      final message = jsonDecode(raw);
      if (message case {'ip': String ip, 'port': int port, 'fp': String fp, 'ts': int ts, 'mac': String mac}) {
        if (!allowed(ip) ||
            port < 1024 ||
            port > 65535 ||
            self == fp ||
            fp.length != 64 ||
            !RegExp(r'^[0-9A-F]+$').hasMatch(fp) ||
            mac.length != 64 ||
            !RegExp(r'^[0-9a-f]+$').hasMatch(mac) ||
            ts < now - (cached ? 86400 : 150) ||
            ts > now + 150) {
          return null;
        }
        final peer = (ip: ip, port: port, fp: fp);
        final received = Digest(List.generate(32, (i) => int.parse(mac.substring(i * 2, i * 2 + 2), radix: 16)));
        if (_sign(peer, ts) == received) return peer;
      }
    } on FormatException {
      return null;
    }
    return null;
  }
}
