import 'dart:collection';

import '../model/signal.dart';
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

bool _shapeProbeRegistered = false;

void _ensureShapeProbeRegistered() {
  if (_shapeProbeRegistered) return;
  _shapeProbeRegistered = true;
  registerSignalShapeProbe(_probeRuntimeSignal);
}

({
  Object backing,
  List<Signal<Object?>> inputs,
  int rank,
  String label,
  bool isDerived,
})?
_probeRuntimeSignal(Signal<Object?> node) => switch (node) {
  final ReadOnlySignal<Object?> r => (
    backing: r._source,
    inputs: const <Signal<Object?>>[],
    rank: 0,
    label: r._source.debugLabel ?? '${r._source.runtimeType}.readOnly',
    isDerived: false,
  ),
  final MutableSignal<Object?> m => (
    backing: m,
    inputs: const <Signal<Object?>>[],
    rank: 0,
    label: m.debugLabel ?? '${m.runtimeType}',
    isDerived: false,
  ),
  final _DerivedSignal<Object?> d => (
    backing: d,
    inputs: d._inputs,
    rank: d._rank,
    label: d._effectiveLabel,
    isDerived: true,
  ),
  _ => null,
};
