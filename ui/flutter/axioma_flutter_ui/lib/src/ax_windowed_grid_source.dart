import 'dart:collection';

typedef AxJson = Map<String, Object?>;
typedef AxGridCall = Future<AxJson> Function(AxJson request);

/// Cursor history contains keys only. At most three decoded windows stay resident.
final class AxWindowedGridSource {
  AxWindowedGridSource(this.fetch);

  final AxGridCall fetch;
  final LinkedHashMap<int, AxJson> _pages = LinkedHashMap<int, AxJson>();
  final Map<int, Object?> _anchors = <int, Object?>{};
  final Map<int, Future<AxJson?>> _pending = <int, Future<AxJson?>>{};
  AxJson filters = <String, Object?>{};
  String? _pin;
  int epoch = 0;

  int get residentWindows => _pages.length;

  void reset(AxJson value) {
    epoch++;
    _pin = null;
    filters = value;
    _pages.clear();
    _pending.clear();
    _anchors.clear();
  }

  Future<AxJson?> page(int index) {
    final AxJson? hit = _pages.remove(index);
    if (hit != null) {
      _pages[index] = hit;
      return Future<AxJson?>.value(hit);
    }
    if (index != 0 && !_anchors.containsKey(index)) {
      throw StateError('Unknown cursor');
    }
    return _pending.putIfAbsent(index, () => _load(index, epoch));
  }

  Future<AxJson?> _load(int index, int revision) async {
    try {
      final AxJson window = await fetch(<String, Object?>{
        'cursor': _anchors[index],
        'filters': filters,
        'pinnedWatermark': _pin,
        'limit': 80,
        'queryEpoch': revision,
      });
      if (revision != epoch || window['queryEpoch'] != revision) return null;
      final List<Object?> rows = window['rows'] as List<Object?>;
      if (rows.length > 80) throw const FormatException('Oversized window');
      _pin = window['pinnedWatermark'] as String?;
      _pages[index] = window;
      if (_pages.length > 3) _pages.remove(_pages.keys.first);
      if (window['cursor'] != null) _anchors[index + 1] = window['cursor'];
      return window;
    } finally {
      if (epoch == revision) {
        _pending.removeWhere((int key, _) => key == index);
      }
    }
  }
}
