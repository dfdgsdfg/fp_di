import 'package:dangular_state_machine/contract.dart';
import 'package:fp_path/fp_path.dart';

import '../page/contract.dart';

/// Immutable diagnostic snapshot of an [OverlayMediator] and its attached
/// router, overlay navigator, scheduler, and page targets.
final class OverlayMediatorSnapshot {
  /// Creates an [OverlayMediatorSnapshot].
  const OverlayMediatorSnapshot({
    required this.isInitialized,
    required this.isDisposed,
    required this.currentPatternPath,
    required this.overlayStackLength,
    required this.visibleOverlayCount,
    required this.topVisibleKey,
    required this.schedulerActiveKey,
    required this.schedulerPendingCount,
    required this.registeredPageTargetCount,
  });

  /// Whether [OverlayMediator.initialize] has completed.
  final bool isInitialized;

  /// Whether [OverlayMediator.dispose] has run.
  final bool isDisposed;

  /// Active router pattern path synced to the overlay navigator, if any.
  final PatternPath<Object?>? currentPatternPath;

  /// Total number of routes currently in the app overlay stack.
  final int overlayStackLength;

  /// Number of routes currently visible for [currentPatternPath].
  final int visibleOverlayCount;

  /// [IdentityKey] of the topmost visible overlay route, or `null` if none.
  final IdentityKey? topVisibleKey;

  /// [IdentityKey] of the currently active scheduled route, or `null` if idle.
  final IdentityKey? schedulerActiveKey;

  /// Number of pending entries waiting in the attached scheduler.
  final int schedulerPendingCount;

  /// Number of currently registered [PageOverlayTarget] instances.
  final int registeredPageTargetCount;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OverlayMediatorSnapshot &&
          other.isInitialized == isInitialized &&
          other.isDisposed == isDisposed &&
          other.currentPatternPath == currentPatternPath &&
          other.overlayStackLength == overlayStackLength &&
          other.visibleOverlayCount == visibleOverlayCount &&
          other.topVisibleKey == topVisibleKey &&
          other.schedulerActiveKey == schedulerActiveKey &&
          other.schedulerPendingCount == schedulerPendingCount &&
          other.registeredPageTargetCount == registeredPageTargetCount;

  @override
  int get hashCode => Object.hash(
    isInitialized,
    isDisposed,
    currentPatternPath,
    overlayStackLength,
    visibleOverlayCount,
    topVisibleKey,
    schedulerActiveKey,
    schedulerPendingCount,
    registeredPageTargetCount,
  );

  @override
  String toString() =>
      'OverlayMediatorSnapshot(initialized=$isInitialized, '
      'disposed=$isDisposed, path=$currentPatternPath, '
      'stack=$overlayStackLength, visible=$visibleOverlayCount, '
      'top=$topVisibleKey, active=$schedulerActiveKey, '
      'pending=$schedulerPendingCount, targets=$registeredPageTargetCount)';
}

/// Coordinates router transitions, overlay navigation, and scheduled queues.
abstract interface class OverlayMediator {
  /// Current diagnostic snapshot of mediator and attached subsystem state.
  OverlayMediatorSnapshot get snapshot;

  /// Reactive stream of deduplicated [OverlayMediatorSnapshot] updates.
  StateSource<OverlayMediatorSnapshot> get snapshots;

  /// Registers [target] to receive scheduled page overlays and route clears.
  ///
  /// Supply an optional [isVisible] callback when [target] belongs to a page
  /// that may remain mounted beneath another route; scheduled overlays for an
  /// invisible target remain pending until [isVisible] returns `true`.
  void registerPageTarget(
    PageOverlayTarget target, {
    bool Function()? isVisible,
  });

  /// Unregisters [target] and dismisses any active overlays on it.
  void unregisterPageTarget(PageOverlayTarget target);

  /// Starts observing router and scheduler state and hooks system back.
  void initialize();

  /// Handles a system back event by dismissing the topmost modal if allowed.
  Future<bool> handleSystemBack();

  /// Detaches listeners, withdraws the active scheduled route, and cleans up.
  void dispose();
}
