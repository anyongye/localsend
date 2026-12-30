import 'dart:async';

import 'package:localsend_app/provider/favorites_provider.dart';
import 'package:localsend_app/provider/local_ip_provider.dart';
import 'package:localsend_app/provider/network/extra_scan_range_provider.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/network/private_discovery.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// Discovers devices in stages, cheapest first: multicast announcement and
/// favorite probes right away, http-based discovery on the subnets only when
/// nothing was confirmed within 1 second.
class StartSmartScan extends AsyncGlobalAction {
  /// Maximum number of interfaces to scan.
  /// If there are more interfaces, the first ones will be used or the user needs to select one.
  static const maxInterfaces = 3;

  @override
  Future<void> reduce() async {
    final favorites = ref.read(favoritesProvider);
    final settings = ref.read(settingsProvider);
    // Windows does not subscribe to network changes. Refresh before deciding
    // whether to allow a subnet fallback, including after a Wi-Fi switch.
    await ref.redux(localIpProvider).dispatchAsync(FetchLocalIpAction());
    await ref.notifier(discoveryOptionsProvider).updateWifi();
    final addresses = ref.read(localIpProvider).localIps;
    if (!ref.notifier(privateDiscoveryProvider).route(addresses)) return;
    final networkInterfaces = addresses.take(maxInterfaces).toList();

    await ref
        .redux(nearbyDevicesProvider)
        .dispatchAsync(
          StartStagedScan(
            favorites: favorites,
            interfaces: networkInterfaces,
            port: settings.port,
            https: settings.https,
            grace: const Duration(seconds: 1),
          ),
        );
    if (networkInterfaces.isNotEmpty) {
      await dispatchAsync(StartExtraRangeScan());
    }
  }
}

/// HTTP based discovery on a fixed set of subnets.
class StartLegacySubnetScan extends AsyncGlobalAction {
  final List<String> subnets;

  StartLegacySubnetScan({
    required this.subnets,
  });

  @override
  Future<void> reduce() async {
    final settings = ref.read(settingsProvider);
    final port = settings.port;
    final https = settings.https;

    await ref.redux(localIpProvider).dispatchAsync(FetchLocalIpAction());
    await ref.notifier(discoveryOptionsProvider).updateWifi();
    final addresses = ref.read(localIpProvider).localIps;
    if (!ref.notifier(privateDiscoveryProvider).route(addresses)) return;
    final allowed = subnets.where(addresses.contains).toList();
    if (allowed.isEmpty) {
      ref.redux(nearbyDevicesProvider).dispatch(StartMulticastScan());
      return;
    }

    // send announcement in parallel
    ref.redux(nearbyDevicesProvider).dispatch(StartMulticastScan());

    await Future.wait<void>([
      for (final subnet in allowed) ref.redux(nearbyDevicesProvider).dispatchAsync(StartLegacyScan(port: port, localIp: subnet, https: https)),
    ]);
    await dispatchAsync(StartExtraRangeScan());
  }
}

class StartExtraRangeScan extends AsyncGlobalAction {
  @override
  Future<void> reduce() async {
    final range = ref.read(extraScanRangeProvider);
    if (range == null) {
      return;
    }
    await ref.redux(localIpProvider).dispatchAsync(FetchLocalIpAction());
    await ref.notifier(discoveryOptionsProvider).updateWifi();
    if (!ref.notifier(privateDiscoveryProvider).route(ref.read(localIpProvider).localIps) ||
        ref.read(nearbyDevicesProvider).runningIps.any((target) => target.contains('-'))) {
      return;
    }

    final settings = ref.read(settingsProvider);
    await ref
        .redux(nearbyDevicesProvider)
        .dispatchAsync(
          StartLegacyScan(port: settings.port, localIp: range.value, https: settings.https),
        );
  }
}
