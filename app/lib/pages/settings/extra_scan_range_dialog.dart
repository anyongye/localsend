import 'package:flutter/material.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/provider/network/extra_scan_range_provider.dart';

Future<({ExtraScanRange? range})?> showExtraScanRangeDialog(
  BuildContext context, {
  required ExtraScanRange? current,
  required String defaultPrefix,
}) {
  var prefix = current?.prefix ?? defaultPrefix;
  var first = current?.first.toString() ?? '';
  var last = current?.last.toString() ?? '';
  final labels = t.settingsTab.network;

  return showDialog<({ExtraScanRange? range})>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final range = ExtraScanRange.tryParse('${prefix.trim()}.${first.trim()}-${last.trim()}');
        return AlertDialog(
          title: Text(labels.extraScanRange),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                initialValue: prefix,
                decoration: InputDecoration(labelText: labels.extraScanPrefix, hintText: '192.168'),
                onChanged: (value) => setState(() => prefix = value),
              ),
              TextFormField(
                initialValue: first,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: labels.extraScanFirst, hintText: '128'),
                onChanged: (value) => setState(() => first = value),
              ),
              TextFormField(
                initialValue: last,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: labels.extraScanLast, hintText: '131'),
                onChanged: (value) => setState(() => last = value),
              ),
              const SizedBox(height: 12),
              Text(
                range == null ? labels.extraScanHelp : '${range.addressRange} · ${range.addressCount} IPs',
              ),
            ],
          ),
          actions: [
            if (current != null)
              TextButton(
                onPressed: () => Navigator.pop<({ExtraScanRange? range})>(context, (range: null)),
                child: Text(t.general.off),
              ),
            TextButton(onPressed: () => Navigator.pop(context), child: Text(t.general.cancel)),
            FilledButton(
              onPressed: range == null ? null : () => Navigator.pop(context, (range: range)),
              child: Text(t.general.save),
            ),
          ],
        );
      },
    ),
  );
}
