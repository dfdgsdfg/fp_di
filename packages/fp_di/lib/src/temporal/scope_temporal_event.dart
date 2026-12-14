import '../model/state.dart';

/// Immutable lifecycle event emitted on the temporal timeline of a `Scope`.
///
/// {@category Observation}
sealed class ScopeTemporalEvent {
  /// Base constructor for immutable [ScopeTemporalEvent] values.
  const ScopeTemporalEvent();
}

/// Emitted immediately before a `Scope.initialize` call delegates to the scope.
///
/// {@category Observation}
final class ScopeInitializeRequested extends ScopeTemporalEvent {
  /// Creates an initialization-requested event.
  const ScopeInitializeRequested();

  @override
  bool operator ==(Object other) => other is ScopeInitializeRequested;

  @override
  int get hashCode => (ScopeInitializeRequested).hashCode;

  @override
  String toString() => 'ScopeInitializeRequested()';
}

/// Emitted when `Scope.initialize` completes without throwing.
///
/// {@category Observation}
final class ScopeInitialized extends ScopeTemporalEvent {
  /// Creates an initialization-completed event.
  const ScopeInitialized();

  @override
  bool operator ==(Object other) => other is ScopeInitialized;

  @override
  int get hashCode => (ScopeInitialized).hashCode;

  @override
  String toString() => 'ScopeInitialized()';
}

/// Emitted when `Scope.initialize` throws [error].
///
/// {@category Observation}
final class ScopeInitializeFailed extends ScopeTemporalEvent {
  /// Creates an initialization-failed event carrying [error].
  const ScopeInitializeFailed(this.error);

  /// The exception or error thrown by `Scope.initialize`.
  final Object error;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScopeInitializeFailed && other.error == error;

  @override
  int get hashCode => Object.hash(ScopeInitializeFailed, error);

  @override
  String toString() => 'ScopeInitializeFailed($error)';
}

/// Emitted when a scope listener observes committed state changes at
/// [revision].
///
/// {@category Observation}
final class ScopeTransitioned extends ScopeTemporalEvent {
  /// Creates a transition event copying [changed] into an unmodifiable list.
  ScopeTransitioned(this.revision, Iterable<(NodeState?, NodeState?)> changed)
    : changed = changed is List<(NodeState?, NodeState?)> && changed.isEmpty
          ? const <(NodeState?, NodeState?)>[]
          : List<(NodeState?, NodeState?)>.unmodifiable(changed);

  /// The scope revision observed when the listener fired.
  final int revision;

  /// The per-node `(earlier, later)` state pairs returned by `changedSince`.
  final List<(NodeState?, NodeState?)> changed;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScopeTransitioned &&
          other.revision == revision &&
          _equalChanges(other.changed, changed);

  @override
  int get hashCode => Object.hash(revision, Object.hashAll(changed));

  @override
  String toString() =>
      'ScopeTransitioned(revision: $revision, changed: ${changed.length})';
}

/// Emitted when `Scope.disposeHold` returns a tracked disposal hold.
///
/// {@category Observation}
final class ScopeHoldOpened extends ScopeTemporalEvent {
  /// Creates a hold-opened event for [debugLabel] and [openHoldCount].
  const ScopeHoldOpened(this.debugLabel, this.openHoldCount);

  /// Optional label passed to `Scope.disposeHold`.
  final String? debugLabel;

  /// Number of tracked open holds after acquiring this hold.
  final int openHoldCount;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScopeHoldOpened &&
          other.debugLabel == debugLabel &&
          other.openHoldCount == openHoldCount;

  @override
  int get hashCode => Object.hash(ScopeHoldOpened, debugLabel, openHoldCount);

  @override
  String toString() =>
      'ScopeHoldOpened($debugLabel, openHoldCount: $openHoldCount)';
}

/// Emitted when a tracked `DisposeHold` closes for the first time.
///
/// {@category Observation}
final class ScopeHoldClosed extends ScopeTemporalEvent {
  /// Creates a hold-closed event for [debugLabel] and [openHoldCount].
  const ScopeHoldClosed(this.debugLabel, this.openHoldCount);

  /// Optional label passed when the hold was created.
  final String? debugLabel;

  /// Number of tracked open holds remaining after closing this hold.
  final int openHoldCount;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScopeHoldClosed &&
          other.debugLabel == debugLabel &&
          other.openHoldCount == openHoldCount;

  @override
  int get hashCode => Object.hash(ScopeHoldClosed, debugLabel, openHoldCount);

  @override
  String toString() =>
      'ScopeHoldClosed($debugLabel, openHoldCount: $openHoldCount)';
}

/// Emitted immediately before `Scope.dispose` delegates to the scope.
///
/// {@category Observation}
final class ScopeDisposalRequested extends ScopeTemporalEvent {
  /// Creates a disposal-requested event recording [ignoreHolds].
  const ScopeDisposalRequested(this.ignoreHolds);

  /// Whether the `dispose` call requested ignoring open holds.
  final bool ignoreHolds;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScopeDisposalRequested && other.ignoreHolds == ignoreHolds;

  @override
  int get hashCode => Object.hash(ScopeDisposalRequested, ignoreHolds);

  @override
  String toString() => 'ScopeDisposalRequested(ignoreHolds: $ignoreHolds)';
}

/// Emitted when `Scope.dispose` settles or when an indirect child disposal
/// reaches `ScopePhase.disposed`.
///
/// {@category Observation}
final class ScopeDisposed extends ScopeTemporalEvent {
  /// Creates a scope-disposed event.
  const ScopeDisposed();

  @override
  bool operator ==(Object other) => other is ScopeDisposed;

  @override
  int get hashCode => (ScopeDisposed).hashCode;

  @override
  String toString() => 'ScopeDisposed()';
}

/// Emitted when `Scope.child` creates a child scope.
///
/// {@category Observation}
final class ScopeChildCreated extends ScopeTemporalEvent {
  /// Creates a child-created event with optional [moduleLabel].
  const ScopeChildCreated(this.moduleLabel);

  /// String representation of the child module, or `null` when omitted.
  final String? moduleLabel;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScopeChildCreated && other.moduleLabel == moduleLabel;

  @override
  int get hashCode => Object.hash(ScopeChildCreated, moduleLabel);

  @override
  String toString() => 'ScopeChildCreated($moduleLabel)';
}

bool _equalChanges(
  List<(NodeState?, NodeState?)> a,
  List<(NodeState?, NodeState?)> b,
) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
