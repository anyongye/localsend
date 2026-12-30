import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/pages/settings/extra_scan_range_dialog.dart';
import 'package:localsend_app/provider/local_ip_provider.dart';
import 'package:localsend_app/provider/network/extra_scan_range_provider.dart';
import 'package:localsend_app/provider/network/private_discovery.dart';
import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:localsend_app/util/discovery_policy.dart';
import 'package:localsend_app/util/private_pair.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:refena_flutter/refena_flutter.dart';

class DiscoveryControls extends StatelessWidget {
  const DiscoveryControls({super.key});

  @override
  Widget build(BuildContext context) {
    final ref = context.ref;
    final options = ref.watch(discoveryOptionsProvider);
    final ips = ref.watch(localIpProvider).localIps;
    final range = ref.watch(extraScanRangeProvider);
    final labels = t.sendTab.pair;
    return Column(
      children: [
        SwitchListTile(
          title: Text(labels.title),
          subtitle: Text(labels.summary),
          value: options.enabled,
          onChanged: (on) async {
            await ref.notifier(privateDiscoveryProvider).configure(options.toggle(on));
          },
        ),
        if (options.enabled) const PrivatePairTile(),
        ListTile(
          title: Text(t.settingsTab.network.extraScanRange),
          subtitle: Text(range?.value ?? t.general.off),
          enabled: options.allowTraditional(ips),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            final service = ref.notifier(extraScanRangeProvider);
            final result = await showExtraScanRangeDialog(
              context,
              current: range,
              defaultPrefix: ips.isEmpty ? '' : ips.first.split('.').take(2).join('.'),
            );
            if (result != null) await service.setRange(result.range);
          },
        ),
      ],
    );
  }
}

class PrivatePairTile extends StatelessWidget {
  const PrivatePairTile({super.key});

  @override
  Widget build(BuildContext context) {
    final ref = context.ref;
    final options = ref.watch(discoveryOptionsProvider);
    final status = ref.watch(privateDiscoveryProvider).status;
    final labels = t.sendTab.pair;
    final text = switch (status) {
      PairStatus.disabled => labels.disabled,
      PairStatus.outside => labels.outside,
      PairStatus.configure => labels.configure,
      PairStatus.unpaired => labels.unpaired,
      PairStatus.network => labels.network,
      PairStatus.https => labels.https,
      PairStatus.connecting => labels.connecting,
      PairStatus.waiting => labels.waiting,
      PairStatus.checking => labels.checking,
      PairStatus.ready => labels.ready,
      PairStatus.blocked => labels.blocked,
      PairStatus.offline => labels.offline,
      PairStatus.cached => labels.cached,
      PairStatus.invalid => labels.invalid,
    };
    return ListTile(
      leading: Icon(status == PairStatus.ready ? Icons.verified_user_outlined : Icons.cloud_outlined),
      title: Text(options.group.isNotEmpty ? options.group : labels.title),
      subtitle: Text(status == PairStatus.outside ? text : '${options.exclusive ? labels.only : labels.mixed} · $text'),
      trailing: const Icon(Icons.settings_outlined),
      onTap: () async {
        final pair = PrivatePair.parse(ref.read(persistenceProvider).privatePair);
        await showDialog<void>(context: context, builder: (_) => _PairDialog(pair, options));
      },
    );
  }
}

class _PairDialog extends StatefulWidget {
  final PrivatePair? pair;
  final DiscoveryOptions options;
  const _PairDialog(this.pair, this.options);

  @override
  State<_PairDialog> createState() => _PairDialogState();
}

class _PairDialogState extends State<_PairDialog> {
  late final _server = TextEditingController(text: widget.options.server);
  late final _rules = TextEditingController(text: widget.options.rules.join('\n'));
  late final _group = TextEditingController(text: widget.options.group);
  late final _ignored = widget.options.ignored.toSet();
  late bool _exclusive = widget.options.exclusive;
  final _input = TextEditingController();
  String? _error;
  String? _testResult;
  bool _testing = false;

  @override
  void dispose() {
    for (final editor in [_server, _rules, _group, _input]) {
      editor.dispose();
    }
    super.dispose();
  }

  List<String> get rules => _rules.text.split(RegExp(r'[\n,;]')).map((s) => s.trim()).where((s) => s.isNotEmpty).toSet().toList();

  Future<void> _save({bool forget = false}) async {
    final server = DiscoveryPolicy.origin(_server.text);
    final pair = _input.text.isEmpty ? widget.pair : PrivatePair.parse(_input.text);
    if (!forget && (server == null || pair == null || rules.any((rule) => !DiscoveryPolicy.validRule(rule)))) {
      setState(() => _error = t.sendTab.pair.error);
      return;
    }
    final options = forget
        ? widget.options
        : DiscoveryOptions(
            enabled: true,
            exclusive: _exclusive,
            server: server!,
            rules: rules,
            group: _group.text.trim(),
            ignored: _ignored.toList(),
          );
    await context.ref
        .notifier(privateDiscoveryProvider)
        .configure(options, pair: !forget && pair?.code != widget.pair?.code ? pair : null, forget: forget);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _test() async {
    final origin = DiscoveryPolicy.origin(_server.text);
    if (origin == null) {
      setState(() => _testResult = t.sendTab.pair.error);
      return;
    }
    final timer = Stopwatch()..start();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    setState(() => _testing = true);
    try {
      final request = await client.getUrl(Uri.parse('$origin/health')).timeout(const Duration(seconds: 6));
      request.followRedirects = false;
      final response = await request.close().timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) throw const FormatException();
      final bytes = await response.expand((chunk) => chunk).take(8).toList().timeout(const Duration(seconds: 5));
      if (utf8.decode(bytes).trim() != 'ok') throw const FormatException();
      if (mounted) setState(() => _testResult = '✓ ${timer.elapsedMilliseconds} ms');
    } catch (_) {
      if (mounted) setState(() => _testResult = t.sendTab.pair.failedTest);
    } finally {
      client.close(force: true);
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _scan() async {
    try {
      const channel = MethodChannel('org.localsend.localsend_app/localsend');
      final raw = await channel.invokeMethod<String>('scanPairingQr');
      if (!mounted || raw == null) return;
      if (raw.startsWith('LSP2:')) {
        final data = jsonDecode(raw.substring(5)) as Map;
        final server = DiscoveryPolicy.origin(data['server'] as String);
        final pair = PrivatePair.parse(data['code'] as String);
        final networks = List<String>.from(data['rules'] as List);
        if (server == null || pair == null || networks.any((rule) => !DiscoveryPolicy.validRule(rule))) throw const FormatException();
        _group.text = data['group'] as String;
        _input.text = pair.code;
        _rules.text = networks.join('\n');
        _server.text = server;
      } else {
        final pair = PrivatePair.parse(raw);
        if (pair == null) throw const FormatException();
        _input.text = pair.code;
      }
      setState(() {
        _error = null;
        _testResult = null;
      });
    } on PlatformException {
      if (mounted) setState(() => _error = t.sendTab.pair.failed);
    } catch (_) {
      if (mounted) setState(() => _error = t.sendTab.pair.bad);
    }
  }

  Future<void> _showQr() async {
    final data =
        'LSP2:${jsonEncode({'server': widget.options.server, 'code': widget.pair!.code, 'rules': widget.options.rules, 'group': widget.options.group})}';
    if (utf8.encode(data).length > 1200) {
      setState(() => _error = t.sendTab.pair.error);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t.sendTab.pair.qr),
        scrollable: true,
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                color: Colors.white,
                padding: const EdgeInsets.all(24),
                child: PrettyQrView.data(data: data),
              ),
              const SizedBox(height: 12),
              Text(t.sendTab.pair.hint),
            ],
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(t.general.close))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final labels = t.sendTab.pair;
    final ips = context.ref.watch(localIpProvider).localIps.where(DiscoveryPolicy.local);
    final peers = context.ref.watch(privateDiscoveryProvider).peers;
    return AlertDialog(
      title: Text(labels.title),
      scrollable: true,
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(labels.help),
            if (defaultTargetPlatform == TargetPlatform.android)
              FilledButton.icon(onPressed: _scan, icon: const Icon(Icons.qr_code_scanner), label: Text(labels.scan)),
            if (widget.pair != null && widget.options.server.isNotEmpty)
              OutlinedButton.icon(onPressed: _showQr, icon: const Icon(Icons.qr_code_2), label: Text(labels.qr)),
            TextField(
              controller: _server,
              autocorrect: false,
              decoration: InputDecoration(labelText: labels.server, hintText: 'https://discovery.example.org'),
            ),
            TextButton(onPressed: _testing ? null : _test, child: Text(_testing ? '…' : _testResult ?? labels.test)),
            TextField(
              controller: _input,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(labelText: labels.code, helperText: widget.pair != null ? labels.existing : null),
            ),
            TextField(
              controller: _group,
              maxLength: 40,
              decoration: InputDecoration(labelText: labels.group),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _exclusive,
              title: Text(labels.exclusive),
              subtitle: Text(labels.exclusiveHint),
              onChanged: (v) => setState(() => _exclusive = v),
            ),
            TextField(
              controller: _rules,
              minLines: 1,
              maxLines: 5,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: labels.networks,
                helperText: labels.rulesHint,
                helperMaxLines: 3,
                hintText: '192.168.*.* / ssid:Home',
              ),
            ),
            if (ips.isNotEmpty)
              TextButton(
                onPressed: () {
                  final network = '${ips.first.split('.').take(3).join('.')}.0/24';
                  _rules.text = {...rules, network}.join('\n');
                },
                child: Text('${labels.current} · ${ips.first}'),
              ),
            for (final peer in peers.where((p) => !_ignored.contains(p.fingerprint)))
              ListTile(
                title: Text(peer.alias),
                subtitle: Text(peer.ip ?? '-'),
                trailing: IconButton(
                  tooltip: labels.hide,
                  icon: const Icon(Icons.visibility_off_outlined),
                  onPressed: () => setState(() => _ignored.add(peer.fingerprint)),
                ),
              ),
            for (final fp in _ignored)
              ListTile(
                title: Text(labels.ignored),
                subtitle: Text(fp.length < 12 ? fp : fp.substring(0, 12)),
                trailing: IconButton(icon: const Icon(Icons.undo), onPressed: () => setState(() => _ignored.remove(fp))),
              ),
            if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ),
      ),
      actions: [
        if (widget.pair != null) TextButton(onPressed: () => _save(forget: true), child: Text(labels.forget)),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t.general.cancel)),
        FilledButton(onPressed: () => _save(), child: Text(t.general.save)),
      ],
    );
  }
}
