import '../bridge/generated/api.dart';

/// Estimate point objects and path storage alongside exact media sizes.
int previewWeight(int points, RenderedMedia? media) =>
    256 +
    points * 64 +
    (media?.png?.lengthInBytes ?? 0) +
    (media?.outline?.lengthInBytes ?? 0);

int strokesWeight(List<RenderedStroke> strokes) => strokes.fold(
  0,
  (bytes, stroke) => bytes + previewWeight(stroke.points.length, stroke.media),
);

/// Keep recent requests, including in-flight ones, shared between grid rebuilds.
/// A fixed tile count alone can retain hundreds of MiB of original PDF images.
class PreviewCache<K, V> {
  PreviewCache(this.capacity, this.weigh);

  final int capacity;
  final int Function(V) weigh;
  final _entries = <K, Future<V>>{};
  final _ready = <K, V>{};
  final _weights = <K, int>{};
  int _bytes = 0;
  static const _budget = 24 * 1024 * 1024;

  void remove(K key) {
    _entries.remove(key);
    _ready.remove(key);
    _bytes -= _weights.remove(key) ?? 0;
  }

  void removeWhere(bool Function(K) test) {
    for (final key in _entries.keys.where(test).toList()) {
      remove(key);
    }
  }

  V? peek(K key) => _ready[key];

  Future<V> get(K key, Future<V> Function() load) {
    final cached = _entries.remove(key);
    if (cached != null) {
      _entries[key] = cached;
      return cached;
    }
    late final Future<V> request;
    request = Future<V>.sync(load).then(
      (value) {
        if (_entries[key] != request) return value;
        final bytes = weigh(value);
        _ready[key] = value;
        _weights[key] = bytes;
        _bytes += bytes;
        while (_bytes > _budget) {
          remove(_entries.keys.first);
        }
        return value;
      },
      onError: (Object error, StackTrace stack) {
        if (_entries[key] == request) remove(key);
        Error.throwWithStackTrace(error, stack);
      },
    );
    _entries[key] = request;
    if (_entries.length > capacity) remove(_entries.keys.first);
    return request;
  }
}
