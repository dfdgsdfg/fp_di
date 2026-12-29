import 'package:fp_cancel/contract.dart';

/// Creates a [CancelController] for an activation episode or a
/// `Dependency.lazy` creation, optionally linked to a [parent] token.
///
/// Pass a factory to `Scope.new` (`cancelControllerFactory`) to plug in a
/// custom `fp_cancel` controller implementation.
///
/// {@category Declaration}
typedef CancelControllerFactory =
    CancelController Function({CancelToken? parent});

/// A hold of the disposal of a scope, from `Scope.disposeHold`.
///
/// While it is open, a requested disposal of the scope or of an ancestor
/// waits, unless a call ignores the holds. Close it when the consumer that
/// took it leaves.
///
/// {@category Lifecycle}
abstract interface class DisposeHold {
  /// Ends the hold. A waiting disposal starts when its last hold closes.
  ///
  /// A second call does nothing, and a call after the disposal started
  /// changes nothing. The call never throws, also inside a mutation of the
  /// runtime, a listener, or a dispose function: the disposal then starts
  /// after that mutation.
  void close();
}
