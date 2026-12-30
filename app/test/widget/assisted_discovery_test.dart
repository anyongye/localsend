import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/model/state/network_state.dart';
import 'package:localsend_app/provider/local_ip_provider.dart';
import 'package:localsend_app/provider/network/private_discovery.dart';
import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/util/discovery_policy.dart';
import 'package:localsend_app/util/private_pair.dart';
import 'package:localsend_app/widget/private_pair_tile.dart';
import 'package:refena_flutter/refena_flutter.dart';

import '../mocks.mocks.dart';

class _Store extends Fake implements PersistenceService {
  @override
  String? get privatePair => null;
  @override
  String? get discoveryOptions => null;
  @override
  String? getExtraScanRange() => null;
  @override
  Future<void> setDiscoveryOptions(String value) async {}
}

class _Addresses extends LocalIpService {
  _Addresses() : super(SettingsService(MockPersistenceService()));
  @override
  NetworkState init() => const NetworkState(localIps: ['192.168.1.9'], initialized: true);
  @override
  get initialAction => null;
}

class _Discovery extends PrivateDiscovery {
  PrivatePair? saved;
  DiscoveryOptions? options;
  @override
  Future<void> configure(DiscoveryOptions value, {PrivatePair? pair, bool forget = false}) async {
    saved = pair;
    options = value;
    await ref.notifier(discoveryOptionsProvider).save(value);
  }
}

void main() {
  testWidgets('toggle standard discovery, import an Android QR, review before saving and switch back', (tester) async {
    final service = _Discovery();
    final secret = 'A' * 43;
    const channel = MethodChannel('org.localsend.localsend_app/localsend');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'scanPairingQr');
      return 'LSP2:${jsonEncode({
        'server': 'https://example.org',
        'group': 'Home',
        'code': secret,
        'rules': ['192.168.0.0/16'],
      })}';
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      RefenaScope(
        overrides: [
          persistenceProvider.overrideWithValue(_Store()),
          localIpProvider.overrideWithNotifier((_) => _Addresses()),
          privateDiscoveryProvider.overrideWithNotifier((_) => service),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: DiscoveryControls())),
        ),
      ),
    );
    expect(find.byType(PrivatePairTile), findsNothing);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(service.options!.exclusive, isTrue);
    await tester.tap(find.byType(PrivatePairTile));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.sendTab.pair.scan));
    await tester.pumpAndSettle();
    expect(service.saved, isNull);
    expect(find.text('https://example.org'), findsOneWidget);
    await tester.tap(find.text(t.general.save));
    await tester.pumpAndSettle();
    expect(service.saved?.code, secret);
    expect(service.options!.rules, ['192.168.0.0/16']);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(find.byType(PrivatePairTile), findsNothing);
  });
}
