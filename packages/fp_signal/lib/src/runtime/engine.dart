import 'dart:collection';

import '../model/signal.dart';
import '../model/signal_identity.dart';
import '../model/signal_shape_graph.dart';

part 'batch_scope.dart';
part 'combinators.dart';
part 'derived_detached.dart';
part 'derived_node.dart';
part 'derived_runtime.dart';
part 'dirty_queue.dart';
part 'extensions.dart';
part 'external_adapter.dart';
part 'listener_list.dart';
part 'mutable_signal.dart';
part 'selective.dart';

bool _shapeProbeRegistered = false;

void _ensureShapeProbeRegistered() {
  if (_shapeProbeRegistered) return;
  _shapeProbeRegistered = true;
  registerSignalShapeProbe(_probeRuntimeSignal);
  registerSignalBackingResolver(_resolveRuntimeIdentity);
}

({Object backing, String label})? _resolveRuntimeIdentity(
  Signal<Object?> node,
) => switch (node) {
  final ReadOnlySignal<Object?> r => (
    backing: r._source,
    label: r._source.debugLabel ?? '${r._source.runtimeType}',
  ),
  final MutableSignal<Object?> m => (
    backing: m,
    label: m.debugLabel ?? '${m.runtimeType}',
  ),
  final _DerivedSignal<Object?> d => (backing: d, label: d._effectiveLabel),
  _ => null,
};

({
  Object backing,
  List<Signal<Object?>> inputs,
  int rank,
  String label,
  bool isDerived,
  bool isSelective,
})?
_probeRuntimeSignal(Signal<Object?> node) => switch (node) {
  final ReadOnlySignal<Object?> r => (
    backing: r._source,
    inputs: const <Signal<Object?>>[],
    rank: 0,
    label: r._source.debugLabel ?? '${r._source.runtimeType}.readOnly',
    isDerived: false,
    isSelective: false,
  ),
  final MutableSignal<Object?> m => (
    backing: m,
    inputs: const <Signal<Object?>>[],
    rank: 0,
    label: m.debugLabel ?? '${m.runtimeType}',
    isDerived: false,
    isSelective: false,
  ),
  final _DerivedSignal<Object?> d => (
    backing: d,
    inputs: d._inputs,
    rank: d._rank,
    label: d._effectiveLabel,
    isDerived: true,
    isSelective: d._isSelective,
  ),
  _ => null,
};
