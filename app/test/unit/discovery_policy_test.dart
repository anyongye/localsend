import 'package:localsend_app/util/discovery_policy.dart';
import 'package:test/test.dart';

void main() {
  const ips = ['192.168.1.9', '100.64.129.17'];
  test('fresh installs preserve standard discovery, migration keeps exclusive rules even without a server', () {
    final fresh = DiscoveryOptions.load(null, migrated: false);
    final upgrade = DiscoveryOptions.load(null, migrated: true);
    expect(fresh.enabled, isFalse);
    expect(fresh.server, isEmpty);
    expect(fresh.allowTraditional(ips), isTrue);
    expect(upgrade.allowTraditional(ips), isFalse);
    expect(upgrade.select(ips), ips.last);
    expect(upgrade.allowTraditional([]), isFalse);
    expect(upgrade.allowTraditional([ips.first]), isTrue);
    expect(DiscoveryOptions.load(upgrade.toggle(false).encode(), migrated: true).allowTraditional(ips), isTrue);
  });

  test('CIDR, wildcard, IPv4 and inclusive ranges select the right interface', () {
    for (final rule in ['100.64.0.0/16', '100.64.*.*', '100.64.129.17', '100.64.120.1 - 100.64.129.17']) {
      final options = DiscoveryOptions(enabled: true, rules: [rule]);
      expect(options.select(ips), ips.last);
      expect(options.allowTraditional(ips), isFalse);
      expect(options.allowTraditional([ips.first]), isTrue);
    }
    for (final bad in ['100.64.*.1', '192.168.1.1/33', '1.2.3.4-1.2.3.3', 'ssid:', '100.300.0.0', 'https://example.com']) {
      expect(DiscoveryPolicy.validRule(bad), isFalse);
    }
  });

  test('mixed mode, all networks and Wi-Fi name switches', () {
    const mixed = DiscoveryOptions(enabled: true, exclusive: false);
    expect(mixed.allowTraditional(ips), isTrue);
    expect(mixed.applies(ips), isTrue);
    const all = DiscoveryOptions(enabled: true);
    expect(all.allowTraditional(ips), isFalse);
    const filtered = DiscoveryOptions(enabled: true, rules: ['ssid:Home']);
    expect(filtered.allowTraditional(ips), isFalse);
    expect(filtered.onWifi('Other').allowTraditional(ips), isTrue);
    expect(filtered.onWifi('Home').select(ips), ips.first);
    expect(filtered.onWifi('Home').allowTraditional(ips), isFalse);
  });

  test('local unicast ranges only, HTTPS origins only', () {
    for (final ip in ['10.1.2.3', '172.16.1.2', '172.31.255.254', '192.168.5.3', '100.127.1.1']) {
      expect(DiscoveryPolicy.local(ip), isTrue);
    }
    for (final ip in ['127.0.0.1', '169.254.0.1', '1.1.1.1', '172.32.1.1', '100.128.1.1']) {
      expect(DiscoveryPolicy.local(ip), isFalse);
    }
    expect(DiscoveryPolicy.origin('https://example.org:8443/'), 'https://example.org:8443');
    for (final url in ['http://example.org', 'https://a@b', 'https://a/b', 'https://bad:65536', 'invalid']) {
      expect(DiscoveryPolicy.origin(url), isNull);
    }
  });
}
