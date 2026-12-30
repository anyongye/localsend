import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:refena_flutter/refena_flutter.dart';

final extraScanRangeProvider = NotifierProvider<ExtraScanRangeService, ExtraScanRange?>(
  (ref) => ExtraScanRangeService(ref.read(persistenceProvider)),
);

class ExtraScanRange {
  static const maxThirdOctets = 16;
  static final _pattern = RegExp(r'^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})-([0-9]{1,3})$');

  final String prefix;
  final int first;
  final int last;

  const ExtraScanRange._(this.prefix, this.first, this.last);

  static ExtraScanRange? tryParse(String? value) {
    final match = _pattern.firstMatch(value?.trim() ?? '');
    if (match == null) {
      return null;
    }
    final a = int.parse(match[1]!);
    final b = int.parse(match[2]!);
    final first = int.parse(match[3]!);
    final last = int.parse(match[4]!);
    if (a > 255 || b > 255 || first > last || last > 255 || last - first >= maxThirdOctets) {
      return null;
    }
    return ExtraScanRange._('$a.$b', first, last);
  }

  String get value => '$prefix.$first-$last';
  String get addressRange => '$prefix.$first.0 – $prefix.$last.255';
  int get addressCount => (last - first + 1) * 256;
}

class ExtraScanRangeService extends PureNotifier<ExtraScanRange?> {
  final PersistenceService _persistence;

  ExtraScanRangeService(this._persistence);

  @override
  ExtraScanRange? init() => ExtraScanRange.tryParse(_persistence.getExtraScanRange());

  Future<void> setRange(ExtraScanRange? range) async {
    await _persistence.setExtraScanRange(range?.value);
    state = range;
  }
}
