import '../state/contract.dart';

/// Cooperative cancellation token observed by running commands.
abstract interface class CancelToken {
  /// Whether cancellation has been triggered.
  bool get isCancelled;

  /// Registers [onCancel] and returns a callback that detaches it.
  VoidCallback addListener(VoidCallback onCancel);
}
