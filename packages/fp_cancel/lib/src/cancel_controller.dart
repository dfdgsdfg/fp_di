import 'cancel_token.dart';

/// Write contract for mutable cancellation controllers that expose a read-only
/// [CancelToken] and support explicit cancellation and resource disposal.
abstract interface class CancelController implements CancelToken {
  /// Read-only [CancelToken] view backed by this controller.
  CancelToken get token;

  /// Cancels [token] synchronously with optional causal [reason].
  void cancel([CancelReason? reason]);

  /// Detaches upstream subscriptions or timers without triggering
  /// cancellation.
  void dispose();
}
