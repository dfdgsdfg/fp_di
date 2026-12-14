import 'package:fp_cancel/contract.dart';

/// Why the runtime canceled an activation. Not part of the public API.
enum RuntimeCancelReason {
  /// The disposal of the owner was requested.
  owner,

  /// The withdrawal of a publisher that the activation reads was requested.
  withdrawal,

  /// The active activation started to deactivate.
  deactivation,

  /// A step of the region failed; its rollback follows.
  failure;

  /// Maps this internal runtime reason to an `fp_cancel` [CancelReason].
  CancelReason toCancelReason() => switch (this) {
    RuntimeCancelReason.owner ||
    RuntimeCancelReason.deactivation => const DisposedCancelReason(),
    RuntimeCancelReason.withdrawal => const ExternalCancelReason(
      null,
      'publisher withdrawn',
    ),
    RuntimeCancelReason.failure => const ExternalCancelReason(
      null,
      'activation failed',
    ),
  };
}
