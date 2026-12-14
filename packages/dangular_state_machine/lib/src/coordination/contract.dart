import '../cancel/contract.dart';

/// Non-const identity token grouping commands onto a shared execution lane.
///
/// Using a non-const constructor guarantees each [ExecutionLane] instance keeps
/// unique object identity even when matching [debugLabel] strings appear across
/// separate modules.
final class ExecutionLane {
  /// Creates an execution lane with an optional [debugLabel].
  ExecutionLane([this.debugLabel]);

  /// Optional label shown in diagnostics and string representations.
  final String? debugLabel;

  @override
  String toString() => debugLabel == null
      ? 'ExecutionLane#${identityHashCode(this)}'
      : 'ExecutionLane($debugLabel)';
}

/// Immutable, composable cross-command concurrency and ordering rules.
final class CommandCoordination {
  /// Creates an immutable [CommandCoordination] configuration.
  const CommandCoordination({
    this.lane,
    this.afterLanes = const <ExecutionLane>{},
    this.afterGroups = const <CancelGroup>{},
    this.cancelAndAwaitGroups = const <CancelGroup>{},
    this.dropWhileLanes = const <ExecutionLane>{},
    this.dropWhileGroups = const <CancelGroup>{},
  });

  /// Empty identity coordination rule performing no additional ordering.
  const factory CommandCoordination.none() = CommandCoordination;

  /// Creates coordination serializing runs FIFO onto [lane].
  factory CommandCoordination.onLane(ExecutionLane lane) =>
      CommandCoordination(lane: lane);

  /// Creates coordination waiting for active snapshotted runs on [lanes].
  factory CommandCoordination.afterLanes(Iterable<ExecutionLane> lanes) =>
      CommandCoordination(afterLanes: Set<ExecutionLane>.unmodifiable(lanes));

  /// Creates coordination waiting for active snapshotted runs in [groups].
  factory CommandCoordination.afterGroups(Iterable<CancelGroup> groups) =>
      CommandCoordination(afterGroups: Set<CancelGroup>.unmodifiable(groups));

  /// Creates coordination cancelling [groups] and awaiting active cleanup.
  factory CommandCoordination.cancelAndAwaitGroups(
    Iterable<CancelGroup> groups,
  ) => CommandCoordination(
    cancelAndAwaitGroups: Set<CancelGroup>.unmodifiable(groups),
  );

  /// Creates coordination dropping admissions while any run on [lanes] is busy.
  factory CommandCoordination.dropWhileLanes(Iterable<ExecutionLane> lanes) =>
      CommandCoordination(
        dropWhileLanes: Set<ExecutionLane>.unmodifiable(lanes),
      );

  /// Creates coordination dropping admissions while any run in [groups] runs.
  factory CommandCoordination.dropWhileGroups(Iterable<CancelGroup> groups) =>
      CommandCoordination(
        dropWhileGroups: Set<CancelGroup>.unmodifiable(groups),
      );

  /// Optional FIFO execution lane acquired strictly after barriers settle.
  final ExecutionLane? lane;

  /// Execution lanes whose admission-snapshotted active runs must settle first.
  final Set<ExecutionLane> afterLanes;

  /// Cancel groups whose admission-snapshotted active runs must settle first.
  final Set<CancelGroup> afterGroups;

  /// Cancel groups cancelled at admission whose active runs must settle.
  final Set<CancelGroup> cancelAndAwaitGroups;

  /// Execution lanes that reject incoming admissions while non-empty.
  final Set<ExecutionLane> dropWhileLanes;

  /// Cancel groups that reject incoming admissions while non-empty.
  final Set<CancelGroup> dropWhileGroups;

  /// Whether this coordination adds no lane, barrier, or drop constraints.
  bool get isNone =>
      lane == null &&
      afterLanes.isEmpty &&
      afterGroups.isEmpty &&
      cancelAndAwaitGroups.isEmpty &&
      dropWhileLanes.isEmpty &&
      dropWhileGroups.isEmpty;

  /// Combines two coordination rules, preserving a single [lane].
  ///
  /// Throws [ArgumentError] when both rules specify distinct non-null lanes.
  CommandCoordination merge(CommandCoordination other) {
    final leftLane = lane;
    final rightLane = other.lane;
    if (leftLane != null &&
        rightLane != null &&
        !identical(leftLane, rightLane)) {
      throw ArgumentError(
        'Cannot merge CommandCoordination with distinct ExecutionLanes: '
        '$leftLane and $rightLane.',
      );
    }
    return CommandCoordination(
      lane: leftLane ?? rightLane,
      afterLanes: _unionSets(afterLanes, other.afterLanes),
      afterGroups: _unionSets(afterGroups, other.afterGroups),
      cancelAndAwaitGroups: _unionSets(
        cancelAndAwaitGroups,
        other.cancelAndAwaitGroups,
      ),
      dropWhileLanes: _unionSets(dropWhileLanes, other.dropWhileLanes),
      dropWhileGroups: _unionSets(dropWhileGroups, other.dropWhileGroups),
    );
  }

  /// Operator alias for [merge].
  CommandCoordination operator +(CommandCoordination other) => merge(other);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CommandCoordination &&
          identical(lane, other.lane) &&
          _setEquals(afterLanes, other.afterLanes) &&
          _setEquals(afterGroups, other.afterGroups) &&
          _setEquals(cancelAndAwaitGroups, other.cancelAndAwaitGroups) &&
          _setEquals(dropWhileLanes, other.dropWhileLanes) &&
          _setEquals(dropWhileGroups, other.dropWhileGroups);

  @override
  int get hashCode => Object.hash(
    lane,
    Object.hashAllUnordered(afterLanes),
    Object.hashAllUnordered(afterGroups),
    Object.hashAllUnordered(cancelAndAwaitGroups),
    Object.hashAllUnordered(dropWhileLanes),
    Object.hashAllUnordered(dropWhileGroups),
  );

  @override
  String toString() =>
      'CommandCoordination(lane: $lane, afterLanes: $afterLanes, '
      'afterGroups: $afterGroups, cancelAndAwaitGroups: $cancelAndAwaitGroups, '
      'dropWhileLanes: $dropWhileLanes, dropWhileGroups: $dropWhileGroups)';
}

Set<T> _unionSets<T>(Set<T> left, Set<T> right) {
  if (left.isEmpty && right.isEmpty) return Set<T>.unmodifiable(const []);
  return Set<T>.unmodifiable(<T>{...left, ...right});
}

bool _setEquals<T>(Set<T> a, Set<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final element in a) {
    if (!b.contains(element)) return false;
  }
  return true;
}
