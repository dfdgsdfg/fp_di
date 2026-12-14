part of 'engine.dart';

/// Returns the backing source identity used for parent-listener deduplication
/// and diamond detection without leaking [ReadOnlySignal] or [SignalBridge]
/// wrappers.
Object _backingIdentity(Signal<Object?> node) {
  if (node is ReadOnlySignal<Object?>) {
    return node._source;
  }
  if (node is SignalBridge<Object?>) {
    return node.sourceIdentity;
  }
  return node;
}

int _staticRankOf(Signal<Object?> node) =>
    node is _DerivedSignal<Object?> ? node._rank : 0;

@pragma('vm:prefer-inline')
int _versionOf(Signal<Object?> node) => switch (node) {
  final _DerivedSignal<Object?> derived => derived._version,
  final MutableSignal<Object?> mutable => mutable.version,
  final ReadOnlySignal<Object?> readOnly => readOnly._source.version,
  ConstantSignal<Object?>() => 0,
  final BatchSignalNotifiable<Object?> notifiable => notifiable.version,
  _ => _ExternalSignalAdapter.of(node).version,
};

bool _hasExternalInputIn(List<Signal<Object?>> inputs) {
  for (var i = 0; i < inputs.length; i++) {
    final input = inputs[i];
    if (input is! ConstantSignal<Object?> &&
        input is! _DerivedSignal<Object?> &&
        input is! ReadOnlySignal<Object?> &&
        input is! BatchSignalNotifiable<Object?>) {
      return true;
    }
  }
  return false;
}

bool _tracksGlobalVersionIn(List<Signal<Object?>> inputs) {
  for (var i = 0; i < inputs.length; i++) {
    final input = inputs[i];
    if (input is ConstantSignal<Object?> ||
        input is MutableSignal<Object?> ||
        input is ReadOnlySignal<Object?>) {
      continue;
    }
    if (input is _DerivedSignal<Object?> && input._tracksGlobalVersion) {
      continue;
    }
    return false;
  }
  return true;
}

void _attachSourceParent(
  _DerivedSignal<Object?> child,
  Signal<Object?> parent,
) {
  switch (parent) {
    // MutableSignal implements BatchSignalNotifiable, so it must come first to
    // keep internal derived children on the closure-free direct child list.
    case final MutableSignal<Object?> mutable:
      mutable._addDerivedChild(child);
    case final ReadOnlySignal<Object?> readOnly:
      readOnly._source._addDerivedChild(child);
    case BatchSignalNotifiable<Object?>():
      parent.addListener(child._onParentChanged);
    default:
      _ExternalSignalAdapter.of(parent).attach(child);
  }
}

void _detachSourceParent(
  _DerivedSignal<Object?> child,
  Signal<Object?> parent,
) {
  switch (parent) {
    // Keep MutableSignal before BatchSignalNotifiable to mirror attach order.
    case final MutableSignal<Object?> mutable:
      mutable._removeDerivedChild(child);
    case final ReadOnlySignal<Object?> readOnly:
      readOnly._source._removeDerivedChild(child);
    case BatchSignalNotifiable<Object?>():
      parent.removeListener(child._onParentChanged);
    default:
      _ExternalSignalAdapter.of(parent).detach(child);
  }
}

bool _sameSnapshot(Object? previous, Object? current) =>
    identical(previous, current) || previous == current;

/// Process-wide adapter unifying plain external [Signal] instances as shared
/// rank-0 nodes so diamonds and batches deduplicate without leaking.
final class _ExternalSignalAdapter {
  _ExternalSignalAdapter._(this._source);

  static final Expando<_ExternalSignalAdapter> _adapters =
      Expando<_ExternalSignalAdapter>('fp_signal.external');

  /// Returns the shared adapter of the backing identity of [source], so the
  /// covariant [SignalBridge] views of one external source share one node.
  @pragma('vm:never-inline')
  static _ExternalSignalAdapter of(Signal<Object?> source) {
    final identity = _backingIdentity(source);
    var adapter = _adapters[identity];
    if (adapter == null) {
      adapter = _ExternalSignalAdapter._(source);
      _adapters[identity] = adapter;
    }
    return adapter;
  }

  final Signal<Object?> _source;
  final Set<_DerivedSignal<Object?>> _dependents =
      LinkedHashSet<_DerivedSignal<Object?>>.identity();
  int _version = 0;

  int get version => _version;

  void attach(_DerivedSignal<Object?> dependent) {
    final wasEmpty = _dependents.isEmpty;
    _dependents.add(dependent);
    if (wasEmpty) {
      try {
        _source.addListener(_onSourceChanged);
      } catch (_) {
        // Leave no dependent behind, so a retry subscribes the source again.
        _dependents.remove(dependent);
        rethrow;
      }
    }
  }

  void detach(_DerivedSignal<Object?> dependent) {
    final removed = _dependents.remove(dependent);
    if (removed && _dependents.isEmpty) {
      _source.removeListener(_onSourceChanged);
    }
  }

  void _onSourceChanged() {
    _version++;
    if (_dependents.isNotEmpty) {
      _Scheduler.enqueueFromExternal(_dependents.toList(growable: false));
    }
  }
}
