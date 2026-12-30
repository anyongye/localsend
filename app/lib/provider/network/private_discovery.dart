import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:localsend_app/provider/device_info_provider.dart';
import 'package:localsend_app/provider/http_provider.dart';
import 'package:localsend_app/provider/local_ip_provider.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:localsend_app/util/discovery_policy.dart';
import 'package:localsend_app/util/private_pair.dart';
import 'package:localsend_isolates/isolate.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/rust/api/model.dart';
import 'package:localsend_isolates/util/rust.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:refena_flutter/refena_flutter.dart';

enum PairStatus { disabled, outside, configure, unpaired, network, https, connecting, waiting, checking, ready, blocked, offline, cached, invalid }

typedef PairState = ({PairStatus status, List<Device> peers});

final discoveryOptionsProvider = NotifierProvider<DiscoverySettings, DiscoveryOptions>((ref) => DiscoverySettings());

class DiscoverySettings extends Notifier<DiscoveryOptions> {
  @override
  DiscoveryOptions init() {
    final prefs = ref.read(persistenceProvider);
    return DiscoveryOptions.load(prefs.discoveryOptions, migrated: prefs.privatePair != null);
  }

  Future<void> updateWifi() async {
    final current = state;
    if (!current.needsWifi) return;
    String? name;
    try {
      final raw = await NetworkInfo().getWifiName().timeout(const Duration(seconds: 3));
      final value = raw?.replaceAll(RegExp(r'^"|"$'), '');
      if (value != null && value.isNotEmpty && value != '<unknown ssid>') name = value;
    } catch (_) {
      // No Wi-Fi permission: keep exclusive discovery fail-closed.
    }
    if (current == state && name != state.wifiName) state = current.onWifi(name);
  }

  Future<void> save(DiscoveryOptions options) async {
    state = options;
    await ref.read(persistenceProvider).setDiscoveryOptions(options.encode());
  }
}

final privateDiscoveryProvider = NotifierProvider<PrivateDiscovery, PairState>((ref) => PrivateDiscovery());

class PrivateDiscovery extends Notifier<PairState> {
  StreamSubscription<dynamic>? _addresses;
  bool _started = false;
  bool? _traditional;
  final _recent = <PairEndpoint, int>{};
  final _checks = <PairEndpoint, Future<Device?>>{};
  static int get _now => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  Timer? _poll;
  Timer? _heartbeat;
  WebSocket? _socket;
  HttpClient? _client;
  PairEndpoint? _self;
  int _revision = 0;
  int _check = 0;
  int _retryAt = 0;
  int _delay = 5;
  bool _busy = false;
  bool _triedCache = false;

  @override
  PairState init() => (status: PairStatus.disabled, peers: const <Device>[]);

  void _show(PairStatus status, [List<Device> peers = const []]) => state = (status: status, peers: peers);

  // Pause the isolate itself, including multicast replies and auto-rebind.
  bool route(List<String> ips) {
    final options = ref.read(discoveryOptionsProvider);
    final allow = options.allowTraditional(ips);
    if (_traditional != allow) {
      final previous = _traditional;
      _traditional = allow;
      ref.notifier(nearbyDevicesProvider).traditionalAllowed = allow;
      if (previous != null || !allow) {
        ref.redux(parentIsolateProvider).dispatch(IsolateDiscoveryRestartAction(paused: !allow));
        ref.redux(nearbyDevicesProvider).dispatch(ClearFoundDevicesAction());
      }
    }
    if (_self != null && (!options.enabled || options.select(ips) != _self!.ip)) {
      _reset();
      _show(options.enabled ? PairStatus.outside : PairStatus.disabled);
    }
    return allow && ips.isNotEmpty;
  }

  void start() {
    if (_started) return;
    _started = true;
    _addresses = ref.stream(localIpProvider).listen((event) {
      route(event.next.localIps);
    });
    route(ref.read(localIpProvider).localIps);
    _schedule();
  }

  void _schedule() {
    _poll?.cancel();
    if (ref.read(discoveryOptionsProvider).enabled) {
      _poll = Timer.periodic(const Duration(seconds: 8), (_) => unawaited(refresh()));
      unawaited(refresh());
    } else {
      _show(PairStatus.disabled);
    }
  }

  Future<void> configure(DiscoveryOptions options, {PrivatePair? pair, bool forget = false}) async {
    _reset();
    _show(PairStatus.connecting);
    _poll?.cancel();
    if (pair != null || forget) await ref.read(persistenceProvider).setPrivatePair(pair?.code);
    final saving = ref.notifier(discoveryOptionsProvider).save(options);
    route(ref.read(localIpProvider).localIps);
    await saving;
    _schedule();
  }

  void _disconnect() {
    _check++;
    _heartbeat?.cancel();
    final socket = _socket;
    _socket = null;
    _client?.close(force: true);
    _client = null;
    if (socket != null) unawaited(socket.close());
  }

  void _reset() {
    _revision++;
    _disconnect();
    _self = null;
    _recent.clear();
    _checks.clear();
    _delay = 5;
    _retryAt = 0;
    _triedCache = false;
    _busy = false;
  }

  @override
  void dispose() {
    _poll?.cancel();
    unawaited(_addresses?.cancel());
    _reset();
    super.dispose();
  }

  Future<void> refresh({bool manual = false}) async {
    if (!ref.read(discoveryOptionsProvider).enabled || _busy) return;
    final pair = PrivatePair.parse(ref.read(persistenceProvider).privatePair);
    var revision = _revision;
    _busy = true;
    try {
      // Windows has no connectivity listener here. Only read local adapters.
      await ref.redux(localIpProvider).dispatchAsync(FetchLocalIpAction());
      if (revision != _revision) return;
      await ref.notifier(discoveryOptionsProvider).updateWifi();
      if (revision != _revision) return;
      final options = ref.read(discoveryOptionsProvider);
      final ips = ref.read(localIpProvider).localIps;
      route(ips);
      if (revision != _revision) return;
      if (!options.applies(ips) && ips.isNotEmpty) {
        _show(options.allowTraditional(ips) ? PairStatus.outside : PairStatus.network);
        return;
      }
      if (pair == null || DiscoveryPolicy.origin(options.server) == null) {
        _show(pair == null ? PairStatus.unpaired : PairStatus.configure);
        return;
      }
      final ip = options.select(ips);
      final info = ref.read(deviceFullInfoProvider);
      if (ip == null || !info.https || info.port < 1024) {
        _reset();
        _show(ip == null ? PairStatus.network : PairStatus.https);
        return;
      }
      final local = (ip: ip, port: info.port, fp: info.fingerprint);
      if (local != _self) {
        _reset();
        _self = local;
        _show(PairStatus.connecting);
        revision = _revision;
        _busy = true;
      }
      if (manual) {
        _retryAt = 0;
        _recent.clear();
        _disconnect();
      }
      if (_socket != null || _now < _retryAt) return;
      if (state.peers.isEmpty) _show(PairStatus.connecting);
      final client = _client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
      final socket = await WebSocket.connect(
        Uri.parse(options.server).replace(scheme: 'wss', path: '/v1/pair').toString(),
        customClient: client,
        headers: {'X-LocalSend-Directory': '2', HttpHeaders.authorizationHeader: 'Bearer ${pair.token}'},
        compression: CompressionOptions.compressionOff,
      ).timeout(const Duration(seconds: 12));
      if (revision != _revision) {
        await socket.close();
        return;
      }
      _socket = socket;
      socket.pingInterval = const Duration(seconds: 30);
      void failed() {
        if (socket == _socket) _offline(pair, local);
      }

      void send() {
        if (socket == _socket) socket.add(pair.announce(local, _now));
      }

      socket.listen(
        (dynamic message) {
          if (socket != _socket) return;
          _delay = 5;
          if (message == 'null') {
            _check++;
            _show(PairStatus.waiting);
          } else if (message is String) {
            unawaited(_verify(pair, local, message));
          }
        },
        onDone: failed,
        onError: (Object _) => failed(),
        cancelOnError: true,
      );
      send();
      _heartbeat = Timer.periodic(const Duration(seconds: 45), (_) => send());
    } catch (_) {
      if (revision != _revision) return;
      final local = _self;
      if (local == null || pair == null) {
        _show(PairStatus.network);
      } else {
        _offline(pair, local);
      }
    } finally {
      if (revision == _revision) _busy = false;
    }
  }

  void _offline(PrivatePair pair, PairEndpoint local) {
    _disconnect();
    _retryAt = _now + _delay;
    if (_delay < 80) _delay *= 2;
    if (state.peers.isNotEmpty) {
      _show(PairStatus.cached, state.peers);
      return;
    }
    _show(PairStatus.offline);
    final cached = ref.read(persistenceProvider).lastPeer;
    if (!_triedCache && cached != null) {
      _triedCache = true;
      unawaited(_verify(pair, local, cached, cached: true));
    }
  }

  Future<void> _verify(PrivatePair pair, PairEndpoint local, String raw, {bool cached = false}) async {
    final ticket = ++_check;
    if (raw.length > 8192) {
      _show(PairStatus.invalid);
      return;
    }
    final List<dynamic> records;
    try {
      final decoded = jsonDecode(raw);
      records = decoded is List ? decoded : [decoded];
      if (records.length > 10) throw const FormatException();
    } on FormatException {
      _show(PairStatus.invalid);
      return;
    }
    final now = _now;
    final options = ref.read(discoveryOptionsProvider);
    final accepted = <String, PairEndpoint>{};
    var invalid = false;
    for (final item in records) {
      final endpoint = pair.verify(jsonEncode(item), local.fp, now, cached: cached);
      if (endpoint == null || endpoint.ip == local.ip) {
        invalid = true;
        continue;
      }
      if (!options.ignored.contains(endpoint.fp)) accepted[endpoint.fp] = endpoint;
    }
    if (accepted.isEmpty) {
      _show(
        cached
            ? PairStatus.offline
            : invalid
            ? PairStatus.invalid
            : PairStatus.waiting,
      );
      return;
    }
    final devices = <Device>[];
    final pending = <PairEndpoint>[];
    _recent.removeWhere((_, time) => time < now - 40);
    for (final endpoint in accepted.values) {
      final known = state.peers.where((d) => d.fingerprint == endpoint.fp && d.ip == endpoint.ip && d.port == endpoint.port);
      if (known.isNotEmpty && state.status == PairStatus.ready) {
        devices.add(known.first);
      } else if (!_recent.containsKey(endpoint)) {
        pending.add(endpoint);
      }
    }
    if (pending.isNotEmpty && devices.isEmpty) _show(PairStatus.checking);
    await Future.wait(
      pending.map((peer) async {
        // Overlapping snapshots share a single certificate-pinned request.
        final check = _checks.putIfAbsent(peer, () => _register(peer));
        final device = await check;
        // The removed future was awaited immediately above.
        // ignore: unawaited_futures
        if (identical(_checks[peer], check)) _checks.remove(peer);
        if (ticket != _check) return;
        if (device != null) {
          devices.add(device);
        } else {
          _recent[peer] = now;
        }
      }),
    );
    if (ticket != _check) return;
    if (devices.isEmpty) {
      _show(cached ? PairStatus.offline : PairStatus.blocked);
      return;
    }
    devices.sort((a, b) => a.alias.compareTo(b.alias));
    _show(cached ? PairStatus.cached : PairStatus.ready, devices);
    if (!cached && pending.isNotEmpty) {
      final verified = records.where((r) => r is Map && devices.any((d) => d.fingerprint == r['fp'] && d.ip == r['ip'] && d.port == r['port']));
      try {
        await ref.read(persistenceProvider).savePeer(jsonEncode(verified.toList()));
      } catch (_) {
        // The live connection does not require writable cache storage.
      }
    }
  }

  Future<Device?> _register(PairEndpoint peer) async {
    try {
      final response = await ref
          .read(httpProvider)
          .pinnedTo(peer.fp)
          .register(
            protocol: ProtocolType.https,
            ip: peer.ip,
            port: peer.port,
            payload: ref.read(deviceFullInfoProvider).toRegisterDto(),
          )
          .timeout(const Duration(seconds: 8));
      if (response.fingerprint != peer.fp) return null;
      return response.toDevice(peer.ip, peer.port, true);
    } catch (_) {
      return null;
    }
  }
}
