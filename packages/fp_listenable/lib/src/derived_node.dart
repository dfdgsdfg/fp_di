part of 'engine.dart';

/// Returns the backing source identity used for parent-listener deduplication
/// and diamond detection without leaking [_ReadOnlyValueListenable] wrappers.
Object _backingIdentity(ValueListenable<Object?> node) {
  if (node is _ReadOnlyValueListenable<Object?>) {
    return node._notifier;
  }
  return node;
}

int _staticRankOf(ValueListenable<Object?> node) {
  if (node is _DerivedValueListenable<Object?>) {
    return node._rank;
  }
  return 0;
}

int _attachedVersionOf(ValueListenable<Object?> node) => switch (node) {
  ConstantValueListenable<Object?>() => 0,
  final _DerivedValueListenable<Object?> derived => derived._version,
  final _ReadOnlyValueListenable<Object?> readOnly =>
    readOnly._notifier.version,
  final BatchValueNotifiable<Object?> notifiable => notifiable.version,
  _ => _ExternalSourceAdapter.of(node).version,
};

bool _sameSnapshot(Object? previous, Object? current) =>
    identical(previous, current) || previous == current;

/// Internal base class for all read-only derived [ValueListenable] nodes.
abstract base class _DerivedValueListenable<TOut>
    implements ValueListenable<TOut> {
  _DerivedValueListenable(
    List<ValueListenable<Object?>> inputs, {
    ValueEquals<TOut>? equals,
    String? debugLabel,
  }) : _inputs = List<ValueListenable<Object?>>.unmodifiable(inputs),
       _equals = equals,
       _debugLabel = debugLabel,
       _rank = _computeRank(inputs),
       _uniqueParents = _dedupeParents(inputs),
       _lastVersions = List<int>.filled(inputs.length, -1),
       _lastExternalSnapshots = List<Object?>.filled(inputs.length, null);

  static int _computeRank(List<ValueListenable<Object?>> inputs) {
    var maxParentRank = 0;
    for (final input in inputs) {
      final r = _staticRankOf(input);
      if (r > maxParentRank) {
        maxParentRank = r;
      }
    }
    return maxParentRank + 1;
  }

  static List<ValueListenable<Object?>> _dedupeParents(
    List<ValueListenable<Object?>> inputs,
  ) {
    final seen = Set<Object>.identity();
    final unique = <ValueListenable<Object?>>[];
    for (final input in inputs) {
      if (input is ConstantValueListenable<Object?>) continue;
      final id = _backingIdentity(input);
      if (seen.add(id)) {
        unique.add(input);
      }
    }
    return List<ValueListenable<Object?>>.unmodifiable(unique);
  }

  final List<ValueListenable<Object?>> _inputs;
  final ValueEquals<TOut>? _equals;
  final String? _debugLabel;
  final int _rank;
  final List<ValueListenable<Object?>> _uniqueParents;

  final List<VoidCallback> _listeners = <VoidCallback>[];
  final List<int> _lastVersions;
  final List<Object?> _lastExternalSnapshots;

  int _version = 0;
  bool _hasValue = false;
  TOut? _cachedValue;
  bool _pendingNotify = false;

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
      if (_Scheduler.canPullMidFlush) {
        _pullIfStaleDuringFlush(duringFlush: true);
      }
      return _cachedValue as TOut;
    }
    if (_Scheduler.isBatching) {
      return _compute();
    }
    _ensureFreshDetached();
    return _cachedValue as TOut;
  }

  @override
  void addListener(VoidCallback listener) {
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
  void removeListener(VoidCallback listener) {
    final removed = _listeners.remove(listener);
    if (removed && _listeners.isEmpty) {
      _pendingNotify = false;
      _detachParents();
    }
  }

  void _attachParents() {
    for (final parent in _uniqueParents) {
      switch (parent) {
        case _DerivedValueListenable<Object?>():
        case _ReadOnlyValueListenable<Object?>():
        case BatchValueNotifiable<Object?>():
          parent.addListener(_onParentChanged);
        default:
          _ExternalSourceAdapter.of(parent).attach(this);
      }
    }
  }

  void _detachParents() {
    for (final parent in _uniqueParents) {
      switch (parent) {
        case _DerivedValueListenable<Object?>():
        case _ReadOnlyValueListenable<Object?>():
        case BatchValueNotifiable<Object?>():
          parent.removeListener(_onParentChanged);
        default:
          _ExternalSourceAdapter.of(parent).detach(this);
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
      if (input is ConstantValueListenable<Object?>) continue;
      if (_attachedVersionOf(input) != _lastVersions[i]) {
        return true;
      }
    }
    return false;
  }

  void _ensureFreshOnAttach() {
    _ensureFreshDetached();
    if (_Scheduler.isBatching) {
      for (var i = 0; i < _lastVersions.length; i++) {
        _lastVersions[i] = -1;
      }
      _Scheduler.enqueueDerived(this);
      return;
    }
    // Stamp attached adapter versions so subsequent attached checks match.
    for (var i = 0; i < _inputs.length; i++) {
      final input = _inputs[i];
      if (input is! ConstantValueListenable<Object?>) {
        _lastVersions[i] = _attachedVersionOf(input);
      }
    }
  }

  void _ensureFreshDetached() {
    var changed = !_hasValue;
    final externalReads = _inputs.isEmpty
        ? const <Object?>[]
        : List<Object?>.filled(_inputs.length, null);

    for (var i = 0; i < _inputs.length; i++) {
      final input = _inputs[i];
      switch (input) {
        case ConstantValueListenable<Object?>():
          if (_lastVersions[i] != 0) changed = true;
        case final _DerivedValueListenable<Object?> derived:
          derived._ensureFreshDetached();
          if (derived._version != _lastVersions[i]) changed = true;
        case final _ReadOnlyValueListenable<Object?> readOnly:
          if (readOnly._notifier.version != _lastVersions[i]) changed = true;
        case final BatchValueNotifiable<Object?> notifiable:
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

    if (!changed) return;

    final next = _compute();

    if (_Scheduler.isBatching) {
      for (var i = 0; i < _lastVersions.length; i++) {
        _lastVersions[i] = -1;
      }
    } else {
      for (var i = 0; i < _inputs.length; i++) {
        final input = _inputs[i];
        switch (input) {
          case ConstantValueListenable<Object?>():
            _lastVersions[i] = 0;
          case final _DerivedValueListenable<Object?> derived:
            _lastVersions[i] = derived._version;
          case final _ReadOnlyValueListenable<Object?> readOnly:
            _lastVersions[i] = readOnly._notifier.version;
          case final BatchValueNotifiable<Object?> notifiable:
            _lastVersions[i] = notifiable.version;
          default:
            _lastVersions[i] = _ExternalSourceAdapter.of(input).version;
            _lastExternalSnapshots[i] = externalReads[i];
        }
      }
    }

    if (_hasValue && _valuesEqual(_cachedValue as TOut, next)) {
      return;
    }
    _cachedValue = next;
    _hasValue = true;
    _version++;
  }

  void _pullIfStaleDuringFlush({bool duringFlush = true}) {
    if (!_isAttached) return;
    for (final input in _inputs) {
      if (input is _DerivedValueListenable<Object?>) {
        input._pullIfStaleDuringFlush(duringFlush: duringFlush);
      }
    }
    if (_hasValue && !_hasAttachedVersionMismatch()) return;

    final next = _compute();

    for (var i = 0; i < _inputs.length; i++) {
      final input = _inputs[i];
      switch (input) {
        case ConstantValueListenable<Object?>():
          _lastVersions[i] = 0;
        case _DerivedValueListenable<Object?>():
        case _ReadOnlyValueListenable<Object?>():
        case BatchValueNotifiable<Object?>():
          _lastVersions[i] = _attachedVersionOf(input);
        default:
          _lastVersions[i] = _ExternalSourceAdapter.of(input).version;
          _lastExternalSnapshots[i] = input.value;
      }
    }

    if (_hasValue && _valuesEqual(_cachedValue as TOut, next)) {
      return;
    }
    _cachedValue = next;
    _hasValue = true;
    _version++;
    if (duringFlush) {
      _pendingNotify = true;
      _Scheduler.ensureEnqueuedDuringFlush(this);
    }
  }

  void _flushEvaluate() {
    _pullIfStaleDuringFlush(duringFlush: true);
    if (_pendingNotify) {
      _pendingNotify = false;
      _notifyListeners();
    }
  }

  void _notifyListeners() {
    if (_listeners.isEmpty) return;
    final snapshot = List<VoidCallback>.of(_listeners, growable: false);
    for (final listener in snapshot) {
      if (_listeners.contains(listener)) {
        listener();
      }
    }
  }
}
