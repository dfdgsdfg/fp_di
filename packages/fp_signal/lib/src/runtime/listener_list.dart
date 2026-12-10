part of 'engine.dart';

/// Ref-counted insertion-ordered listener collection supporting O(1) single-
/// listener dispatch and O(L) multi-listener fanout while preserving duplicate
/// registration semantics.
final class _ListenerList {
  SignalListener? _single;
  LinkedHashMap<SignalListener, int>? _multi;
  List<SignalListener>? _cachedSnapshot;
  int _count = 0;
  int _mutationVersion = 0;

  bool get isEmpty => _count == 0;
  bool get isNotEmpty => _count > 0;

  SignalListener? get singleOrNull => _multi == null ? _single : null;

  void add(SignalListener listener) {
    _mutationVersion++;
    _cachedSnapshot = null;
    if (_count == 0) {
      _single = listener;
      _count = 1;
      return;
    }
    var multi = _multi;
    if (multi == null) {
      multi = LinkedHashMap<SignalListener, int>();
      multi[_single!] = 1;
      _single = null;
      _multi = multi;
    }
    multi[listener] = (multi[listener] ?? 0) + 1;
    _count++;
  }

  bool remove(SignalListener listener) {
    if (_count == 0) return false;
    final multi = _multi;
    if (multi == null) {
      if (_single == listener) {
        _single = null;
        _count = 0;
        _mutationVersion++;
        _cachedSnapshot = null;
        return true;
      }
      return false;
    }
    final remaining = multi[listener];
    if (remaining == null) return false;
    if (remaining == 1) {
      multi.remove(listener);
    } else {
      multi[listener] = remaining - 1;
    }
    _count--;
    if (_count == 0) {
      _multi = null;
    }
    _mutationVersion++;
    _cachedSnapshot = null;
    return true;
  }

  void clear() {
    _single = null;
    _multi = null;
    _cachedSnapshot = null;
    _count = 0;
    _mutationVersion++;
  }

  void notifyMulti() {
    final multi = _multi;
    if (multi == null) {
      _single?.call();
      return;
    }
    var snapshot = _cachedSnapshot;
    if (snapshot == null) {
      if (multi.length == _count) {
        snapshot = List<SignalListener>.of(multi.keys, growable: false);
      } else {
        snapshot = <SignalListener>[
          for (final MapEntry(:key, :value) in multi.entries)
            for (var i = 0; i < value; i++) key,
        ];
      }
      _cachedSnapshot = snapshot;
    }
    final startVersion = _mutationVersion;
    for (var i = 0; i < snapshot.length; i++) {
      final listener = snapshot[i];
      if (_mutationVersion == startVersion) {
        listener();
      } else {
        if (_count == 0) return;
        final currentMulti = _multi;
        if (currentMulti != null
            ? currentMulti.containsKey(listener)
            : _single == listener) {
          listener();
        }
      }
    }
  }
}
