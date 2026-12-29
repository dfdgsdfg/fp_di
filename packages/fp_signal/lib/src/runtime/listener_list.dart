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

  @pragma('vm:never-inline')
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
    Object? firstError;
    StackTrace? firstStackTrace;
    Map<SignalListener, int>? dispatched;
    final startVersion = _mutationVersion;
    for (var i = 0; i < snapshot.length; i++) {
      final listener = snapshot[i];
      try {
        if (_mutationVersion == startVersion) {
          listener();
        } else {
          if (_count == 0) break;
          if (dispatched == null) {
            dispatched = <SignalListener, int>{};
            for (var j = 0; j < i; j++) {
              final prior = snapshot[j];
              dispatched[prior] = (dispatched[prior] ?? 0) + 1;
            }
          }
          final currentMulti = _multi;
          final currentCount = currentMulti != null
              ? (currentMulti[listener] ?? 0)
              : (_single == listener ? 1 : 0);
          final alreadyDispatched = dispatched[listener] ?? 0;
          if (alreadyDispatched < currentCount) {
            dispatched[listener] = alreadyDispatched + 1;
            listener();
          }
        }
      } catch (error, stackTrace) {
        if (firstError == null) {
          firstError = error;
          firstStackTrace = stackTrace;
        }
      }
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStackTrace!);
    }
  }
}

/// Direct child list for internal [_DerivedSignal] subscribers, bypassing
/// tear-off closures and `LinkedHashMap` lookups on internal graph edges.
final class _DerivedChildList {
  _DerivedSignal<Object?>? _single;
  List<_DerivedSignal<Object?>>? _multi;
  int _count = 0;

  bool get isEmpty => _count == 0;
  bool get isNotEmpty => _count > 0;

  _DerivedSignal<Object?>? get singleOrNull => _multi == null ? _single : null;

  void add(_DerivedSignal<Object?> child) {
    if (_count == 0) {
      _single = child;
      _count = 1;
      return;
    }
    var multi = _multi;
    if (multi == null) {
      multi = <_DerivedSignal<Object?>>[_single!, child];
      _single = null;
      _multi = multi;
      _count = 2;
      return;
    }
    multi.add(child);
    _count++;
  }

  bool remove(_DerivedSignal<Object?> child) {
    if (_count == 0) return false;
    final multi = _multi;
    if (multi == null) {
      if (identical(_single, child)) {
        _single = null;
        _count = 0;
        return true;
      }
      return false;
    }
    final lastIdx = multi.length - 1;
    var foundIdx = -1;
    if (identical(multi[lastIdx], child)) {
      foundIdx = lastIdx;
    } else {
      for (var i = 0; i < lastIdx; i++) {
        if (identical(multi[i], child)) {
          foundIdx = i;
          break;
        }
      }
    }
    if (foundIdx < 0) return false;
    final last = multi.removeLast();
    if (foundIdx < multi.length) {
      multi[foundIdx] = last;
    }
    _count--;
    if (_count == 1) {
      _single = multi[0];
      _multi = null;
    } else if (_count == 0) {
      _multi = null;
    }
    return true;
  }

  void clear() {
    _single = null;
    _multi = null;
    _count = 0;
  }

  @pragma('vm:prefer-inline')
  void enqueueAll() {
    final multi = _multi;
    if (multi == null) {
      final single = _single;
      if (single != null) {
        single._runtime?.settledCommitEpoch = 0;
        _Scheduler.enqueueDerived(single);
      }
      return;
    }
    for (var i = 0; i < multi.length; i++) {
      final child = multi[i];
      child._runtime?.settledCommitEpoch = 0;
      _Scheduler._dirtyQueue.enqueue(child);
    }
    _Scheduler.flushIfNeeded();
  }
}
