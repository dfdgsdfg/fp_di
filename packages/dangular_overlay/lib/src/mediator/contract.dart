import '../page/contract.dart';

/// Coordinates router transitions, overlay navigation, and scheduled queues.
abstract interface class OverlayMediator {
  /// Registers [target] to receive scheduled page overlays and route clears.
  void registerPageTarget(PageOverlayTarget target);

  /// Unregisters [target] and dismisses any active overlays on it.
  void unregisterPageTarget(PageOverlayTarget target);

  /// Starts observing router and scheduler state and hooks system back.
  void initialize();

  /// Handles a system back event by dismissing the topmost modal if allowed.
  Future<bool> handleSystemBack();

  /// Detaches listeners, withdraws the active scheduled route, and cleans up.
  void dispose();
}
