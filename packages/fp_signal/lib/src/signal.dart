part of 'engine.dart';

/// Synchronous listener callback invoked when a [Signal] notifies dependents.
typedef SignalListener = void Function();

/// Custom equality predicate for filtering redundant updates.
typedef SignalEquals<T> = bool Function(T previous, T next);

/// Synchronous time-varying value (`Time -> T`) supporting direct lookup and
/// push invalidation callbacks.
abstract interface class Signal<T> {
  /// Current value at the caller's observation point.
  T get value;

  /// Registers [listener] to be notified when the signal changes.
  void addListener(SignalListener listener);

  /// Unregisters a previously added [listener].
  void removeListener(SignalListener listener);
}

/// Optional contract for a bridge adapter that wraps an external observable
/// source.
///
/// Several covariant adapters of one external source return the same
/// [sourceIdentity]. An example is the `Signal<int>` and `Signal<Object?>`
/// views of one Flutter `ValueNotifier<int>`. The scheduler and
/// [SignalShapeGraph] treat them as one rank-0 source: a diamond over two such
/// adapters attaches one upstream listener and notifies once for each change.
abstract interface class SignalBridge<T> implements Signal<T> {
  /// Opaque identity object that all covariant adapters of one external
  /// source share.
  ///
  /// The scheduler uses it as an [Expando] key, so it must not be a [String],
  /// a [num], a [bool], `null`, or a record. It should not give access to the
  /// source itself.
  Object get sourceIdentity;

  /// Optional label used by static graph diagnostics.
  String? get debugLabel;
}

/// Pure immutable constant signal (identity unit for algebraic laws).
base class ConstantSignal<T> implements Signal<T> {
  /// Creates a constant signal holding [value].
  const ConstantSignal(this.value, {this.debugLabel});

  @override
  final T value;

  /// Optional label used by static graph diagnostics.
  final String? debugLabel;

  @override
  void addListener(SignalListener listener) {}

  @override
  void removeListener(SignalListener listener) {}
}

/// Entry-point constructors for constant [Signal] instances.
abstract final class Signals {
  /// Creates a [ConstantSignal] holding [value].
  static Signal<T> constant<T>(T value, {String? debugLabel}) =>
      ConstantSignal<T>(value, debugLabel: debugLabel);
}

/// Ref-counted insertion-ordered listener collection supporting O(1) single-
/// listener dispatch and O(L) multi-listener fanout while preserving duplicate
/// registration semantics.
final class _ListenerList {
  SignalListener? _single;
  LinkedHashMap<SignalListener, int>? _multi;
  int _count = 0;

  bool get isEmpty => _count == 0;
  bool get isNotEmpty => _count > 0;

  SignalListener? get singleOrNull => _multi == null ? _single : null;

  void add(SignalListener listener) {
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
    return true;
  }

  void clear() {
    _single = null;
    _multi = null;
    _count = 0;
  }

  void notifyMulti({bool Function()? isStopped}) {
    final multi = _multi;
    if (multi == null) {
      _single?.call();
      return;
    }
    final List<SignalListener> snapshot;
    if (multi.length == _count) {
      snapshot = List<SignalListener>.of(multi.keys, growable: false);
    } else {
      snapshot = <SignalListener>[
        for (final MapEntry(:key, :value) in multi.entries)
          for (var i = 0; i < value; i++) key,
      ];
    }
    for (final listener in snapshot) {
      if (isStopped != null && isStopped()) return;
      final currentMulti = _multi;
      if (currentMulti != null
          ? currentMulti.containsKey(listener)
          : _single == listener) {
        listener();
      }
    }
  }
}
