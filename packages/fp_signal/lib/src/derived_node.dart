part of 'engine.dart';

/// Returns the backing source identity used for parent-listener deduplication
/// and diamond detection without leaking [ReadOnlySignal] wrappers.
Object _backingIdentity(Signal<Object?> node) {
  if (node is ReadOnlySignal<Object?>) {
    return node._source;
  }
  return node;
}

int _staticRankOf(Signal<Object?> node) {
  if (node is _DerivedSignal<Object?>) {
    return node._rank;
  }
  return 0;
}

int _attachedVersionOf(Signal<Object?> node) => switch (node) {
  ConstantSignal<Object?>() => 0,
  final _DerivedSignal<Object?> derived => derived._version,
  final ReadOnlySignal<Object?> readOnly => readOnly._source.version,
  final BatchSignalNotifiable<Object?> notifiable => notifiable.version,
  _ => _ExternalSignalAdapter.of(node).version,
};

bool _sameSnapshot(Object? previous, Object? current) =>
    identical(previous, current) || previous == current;

/// Internal base class for all read-only derived [Signal] nodes.
abstract base class _DerivedSignal<TOut> implements Signal<TOut> {
  _DerivedSignal(
    List<Signal<Object?>> inputs, {
    SignalEquals<TOut>? equals,
    String? debugLabel,
  }) : _inputs = List<Signal<Object?>>.unmodifiable(inputs),
       _equals = equals,
       _debugLabel = debugLabel,
       _rank = _computeRank(inputs),
       _uniqueParents = _dedupeParents(inputs),
       _lastVersions = List<int>.filled(inputs.length, -1),
       _lastExternalSnapshots = List<Object?>.filled(inputs.length, null);

  static int _computeRank(List<Signal<Object?>> inputs) {
    var maxParentRank = 0;
    for (final input in inputs) {
      final r = _staticRankOf(input);
      if (r > maxParentRank) {
        maxParentRank = r;
      }
    }
    return maxParentRank + 1;
  }

  static List<Signal<Object?>> _dedupeParents(List<Signal<Object?>> inputs) {
    final seen = Set<Object>.identity();
    final unique = <Signal<Object?>>[];
    for (final input in inputs) {
      if (input is ConstantSignal<Object?>) continue;
      final id = _backingIdentity(input);
      if (seen.add(id)) {
        unique.add(input);
      }
    }
    return List<Signal<Object?>>.unmodifiable(unique);
  }

  final List<Signal<Object?>> _inputs;
  final SignalEquals<TOut>? _equals;
  final String? _debugLabel;
  final int _rank;
  final List<Signal<Object?>> _uniqueParents;

  final _ListenerList _listeners = _ListenerList();
  final List<int> _lastVersions;
  final List<Object?> _lastExternalSnapshots;

  int _version = 0;
  bool _hasValue = false;
  TOut? _cachedValue;
  bool _pendingNotify = false;
  bool _enqueued = false;
  bool _enqueuedNextWave = false;
  int _settledCommitEpoch = 0;
  int _lastPullVisitEpoch = 0;
  int _lastDetachedVisitEpoch = 0;

  bool get _isAttached => _listeners.isNotEmpty;

  String get _defaultLabel;

  String get _effectiveLabel => _debugLabel ?? _defaultLabel;

  /// Evaluates the derived output synchronously from current input values.
  TOut _compute();

  bool _valuesEqual(TOut previous, TOut next) {
    if (identical(previous, next)) return true;
    final equals = _equals;
    return equals != null ? equals(previous, next) : previous == next;
  }

  @override
  TOut get value {
    if (_isAttached) {
      if (_Scheduler.canPullMidFlush &&
          _settledCommitEpoch != _Scheduler.flushCommitEpoch) {
        _pullIfStaleDuringFlush(_Scheduler.nextPullVisitEpoch());
      }
      return _cachedValue as TOut;
    }
    if (_Scheduler.isBatching) {
      return _compute();
    }
    _ensureFreshDetached(_Scheduler.nextDetachedVisitEpoch());
    return _cachedValue as TOut;
  }

  @override
  void addListener(SignalListener listener) {
    final wasDetached = _listeners.isEmpty;
    _listeners.add(listener);
    if (wasDetached) {
      _attachParents();
      try {
        _ensureFreshOnAttach();
      } catch (_) {
        _listeners.remove(listener);
        _detachParents();
        rethrow;
      }
    }
  }

  @override
  void removeListener(SignalListener listener) {
    final removed = _listeners.remove(listener);
    if (removed && _listeners.isEmpty) {
      _pendingNotify = false;
      _detachParents();
    }
  }

  void _attachParents() {
    for (final parent in _uniqueParents) {
      switch (parent) {
        case _DerivedSignal<Object?>():
        case ReadOnlySignal<Object?>():
        case BatchSignalNotifiable<Object?>():
          parent.addListener(_onParentChanged);
        default:
          _ExternalSignalAdapter.of(parent).attach(this);
      }
    }
  }

  void _detachParents() {
    for (final parent in _uniqueParents) {
      switch (parent) {
        case _DerivedSignal<Object?>():
        case ReadOnlySignal<Object?>():
        case BatchSignalNotifiable<Object?>():
          parent.removeListener(_onParentChanged);
        default:
          _ExternalSignalAdapter.of(parent).detach(this);
      }
    }
  }

  void _onParentChanged() {
    if (!_isAttached) return;
    _Scheduler.enqueueDerived(this);
  }

  bool _hasAttachedVersionMismatch() {
    for (var i = 0; i < _inputs.length; i++) {
      final input = _inputs[i];
      if (input is ConstantSignal<Object?>) continue;
      if (_attachedVersionOf(input) != _lastVersions[i]) {
        return true;
      }
    }
    return false;
  }

  void _ensureFreshOnAttach() {
    _ensureFreshDetached(_Scheduler.nextDetachedVisitEpoch());
    if (_Scheduler.isBatching) {
      for (var i = 0; i < _lastVersions.length; i++) {
        _lastVersions[i] = -1;
      }
      _settledCommitEpoch = 0;
      _Scheduler.enqueueDerived(this);
      return;
    }
    // Stamp attached adapter versions so subsequent attached checks match.
    for (var i = 0; i < _inputs.length; i++) {
      final input = _inputs[i];
      if (input is! ConstantSignal<Object?>) {
        _lastVersions[i] = _attachedVersionOf(input);
      }
    }
    if (_Scheduler.canPullMidFlush) {
      _settledCommitEpoch = _Scheduler.flushCommitEpoch;
    }
  }

  void _ensureFreshDetached(int visitEpoch) {
    if (_lastDetachedVisitEpoch == visitEpoch) return;

    var changed = !_hasValue;
    final externalReads = _inputs.isEmpty
        ? const <Object?>[]
        : List<Object?>.filled(_inputs.length, null);

    for (var i = 0; i < _inputs.length; i++) {
      final input = _inputs[i];
      switch (input) {
        case ConstantSignal<Object?>():
          if (_lastVersions[i] != 0) changed = true;
        case final _DerivedSignal<Object?> derived:
          derived._ensureFreshDetached(visitEpoch);
          if (derived._version != _lastVersions[i]) changed = true;
        case final ReadOnlySignal<Object?> readOnly:
          if (readOnly._source.version != _lastVersions[i]) changed = true;
        case final BatchSignalNotifiable<Object?> notifiable:
          if (notifiable.version != _lastVersions[i]) changed = true;
        default:
          final snapshot = input.value;
          externalReads[i] = snapshot;
          if (!_hasValue ||
              !_sameSnapshot(_lastExternalSnapshots[i], snapshot)) {
            changed = true;
          }
      }
    }

    if (!changed) {
      if (!_Scheduler.isBatching) {
        _lastDetachedVisitEpoch = visitEpoch;
      }
      return;
    }

    final next = _compute();

    if (_Scheduler.isBatching) {
      for (var i = 0; i < _lastVersions.length; i++) {
        _lastVersions[i] = -1;
      }
    } else {
      for (var i = 0; i < _inputs.length; i++) {
        final input = _inputs[i];
        switch (input) {
          case ConstantSignal<Object?>():
            _lastVersions[i] = 0;
          case final _DerivedSignal<Object?> derived:
            _lastVersions[i] = derived._version;
          case final ReadOnlySignal<Object?> readOnly:
            _lastVersions[i] = readOnly._source.version;
          case final BatchSignalNotifiable<Object?> notifiable:
            _lastVersions[i] = notifiable.version;
          default:
            _lastVersions[i] = _ExternalSignalAdapter.of(input).version;
            _lastExternalSnapshots[i] = externalReads[i];
        }
      }
      _lastDetachedVisitEpoch = visitEpoch;
    }

    if (_hasValue && _valuesEqual(_cachedValue as TOut, next)) {
      return;
    }
    _cachedValue = next;
    _hasValue = true;
    _version++;
  }

  /// Recomputes locally once ancestors are already settled. Returns true if
  /// [_cachedValue] / [_version] changed.
  bool _recomputeIfStale() {
    if (_hasValue && !_hasAttachedVersionMismatch()) {
      _settledCommitEpoch = _Scheduler.flushCommitEpoch;
      return false;
    }

    final next = _compute();

    for (var i = 0; i < _inputs.length; i++) {
      final input = _inputs[i];
      switch (input) {
        case ConstantSignal<Object?>():
          _lastVersions[i] = 0;
        case _DerivedSignal<Object?>():
        case ReadOnlySignal<Object?>():
        case BatchSignalNotifiable<Object?>():
          _lastVersions[i] = _attachedVersionOf(input);
        default:
          _lastVersions[i] = _ExternalSignalAdapter.of(input).version;
          _lastExternalSnapshots[i] = input.value;
      }
    }

    _settledCommitEpoch = _Scheduler.flushCommitEpoch;

    if (_hasValue && _valuesEqual(_cachedValue as TOut, next)) {
      return false;
    }
    _cachedValue = next;
    _hasValue = true;
    _version++;
    return true;
  }

  void _pullIfStaleDuringFlush(int visitEpoch) {
    if (!_isAttached) return;
    if (_settledCommitEpoch == _Scheduler.flushCommitEpoch) return;
    if (_lastPullVisitEpoch == visitEpoch) return;
    _lastPullVisitEpoch = visitEpoch;

    for (final input in _inputs) {
      if (input is _DerivedSignal<Object?>) {
        input._pullIfStaleDuringFlush(visitEpoch);
      }
    }

    if (_recomputeIfStale()) {
      _pendingNotify = true;
      _Scheduler.ensureEnqueuedDuringFlush(this);
    }
  }

  void _flushEvaluate() {
    if (_settledCommitEpoch != _Scheduler.flushCommitEpoch &&
        _recomputeIfStale()) {
      _pendingNotify = true;
    }
    if (_pendingNotify) {
      _pendingNotify = false;
      _notifyListeners();
    }
  }

  void _notifyListeners() {
    if (_listeners.isEmpty) return;
    final single = _listeners.singleOrNull;
    if (single != null) {
      single();
      return;
    }
    _listeners.notifyMulti();
  }
}
