import 'dart:convert';

import 'package:collection/collection.dart';

/// IPv4 rules only classify local interfaces. No host enumeration is involved.
abstract final class DiscoveryPolicy {
  static int? ipv4(String value) {
    final parts = value.split('.');
    if (parts.length != 4) return null;
    var result = 0;
    for (final part in parts) {
      final n = int.tryParse(part);
      if (n == null || n < 0 || n > 255 || '$n' != part) return null;
      result = (result << 8) | n;
    }
    return result;
  }

  static bool local(String value) {
    final n = ipv4(value);
    if (n == null) return false;
    return n >> 24 == 10 || n >> 20 == 0xac1 || n >> 16 == 0xc0a8 || n >> 22 == 0x191;
  }

  static (int, int)? bounds(String rule) {
    if (rule.contains('*')) {
      final p = rule.split('.');
      final i = p.indexOf('*');
      if (p.length != 4 || i < 1 || p.skip(i).any((e) => e != '*')) return null;
      final base = p.map((e) => e == '*' ? '0' : e).join('.');
      return bounds('$base/${i * 8}');
    }
    if (rule.contains('-')) {
      final p = rule.split('-');
      if (p.length != 2) return null;
      final a = ipv4(p.first.trim());
      final b = ipv4(p.last.trim());
      if (a == null || b == null || a > b) return null;
      return (a, b);
    }
    final p = rule.split('/');
    final a = ipv4(p.first);
    final bits = p.length == 1 ? 32 : int.tryParse(p.last);
    if (a == null || p.length > 2 || bits == null || bits < 0 || bits > 32) return null;
    final mask = (1 << (32 - bits)) - 1;
    return (a & ~mask, a | mask);
  }

  static bool validRule(String rule) => rule.startsWith('ssid:') ? rule.substring(5).trim().isNotEmpty : bounds(rule) != null;

  static bool matches(String address, String rule) {
    final ip = ipv4(address);
    final range = bounds(rule);
    return ip != null && range != null && ip >= range.$1 && ip <= range.$2;
  }

  static String? origin(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path != '' && uri.path != '/') ||
        uri.port <= 0 ||
        uri.port > 65535) {
      return null;
    }
    return uri.origin;
  }
}

class DiscoveryOptions {
  final String? wifiName;
  final bool enabled;
  final bool exclusive;
  final String server;
  final List<String> rules;
  final String group;
  final List<String> ignored;

  const DiscoveryOptions({
    this.wifiName,
    this.enabled = false,
    this.exclusive = true,
    this.server = '',
    this.rules = const [],
    this.group = '',
    this.ignored = const [],
  });

  factory DiscoveryOptions.load(String? raw, {required bool migrated}) {
    // Only previously paired installations inherit the old, editable network.
    if (raw == null) return migrated ? const DiscoveryOptions(enabled: true, rules: ['100.64.0.0/16']) : const DiscoveryOptions();
    try {
      final data = jsonDecode(raw) as Map;
      return DiscoveryOptions(
        enabled: data['enabled'] as bool,
        exclusive: data['exclusive'] as bool,
        server: data['server'] as String,
        group: data['group'] as String,
        rules: List<String>.from(data['rules'] as List),
        ignored: List<String>.from(data['ignored'] as List),
      );
    } catch (_) {
      return const DiscoveryOptions(enabled: true);
    }
  }

  String encode() => jsonEncode({'enabled': enabled, 'exclusive': exclusive, 'server': server, 'rules': rules, 'group': group, 'ignored': ignored});

  DiscoveryOptions toggle(bool on) =>
      DiscoveryOptions(enabled: on, exclusive: exclusive, server: server, rules: rules, group: group, ignored: ignored);

  bool get needsWifi => enabled && rules.any((rule) => rule.startsWith('ssid:'));
  bool get wifiMatches => needsWifi && wifiName != null && rules.contains('ssid:$wifiName');

  DiscoveryOptions onWifi(String? name) => DiscoveryOptions(
    enabled: enabled,
    exclusive: exclusive,
    server: server,
    rules: rules,
    group: group,
    ignored: ignored,
    wifiName: name,
  );

  String? select(List<String> ips) {
    final local = ips.where(DiscoveryPolicy.local);
    final matched = local.firstWhereOrNull((ip) => rules.any((rule) => DiscoveryPolicy.matches(ip, rule)));
    return matched ?? (rules.isEmpty || wifiMatches ? local.firstOrNull : null);
  }

  bool applies(List<String> ips) =>
      enabled && (rules.isEmpty || wifiMatches || ips.any((ip) => rules.any((rule) => DiscoveryPolicy.matches(ip, rule))));

  bool allowTraditional(List<String> ips) => !enabled || !exclusive || (ips.isNotEmpty && !applies(ips) && (!needsWifi || wifiName != null));
}
