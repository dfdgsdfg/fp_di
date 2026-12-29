import 'dart:async';

import 'package:fp_cancel/contract.dart';
import 'package:fp_key/contract.dart';

import '../../model/key.dart';

/// Internal non-error signal thrown when a selected conditional branch needs
/// unresolved [missing] keys, triggering clean episode-prefix rollback and
/// dormant parking instead of an activation failure.
final class BranchUnsatisfiedSignal implements Exception {
  /// Creates a signal naming the unresolved [missing] branch keys.
  const BranchUnsatisfiedSignal(this.missing);

  /// Unresolved keys of the chosen branch in declaration order.
  final List<IdentityKey> missing;
}

/// The operations a component uses while it activates. Only the runtime
/// implements and calls it.
abstract interface class DiContext {
  /// Reads the value of [key], or of the default key of [T]. The runtime
  /// records the read for change tracking. Throws `UnavailableKeyException`
  /// when the key does not resolve.
  T require<T>({TypedIdentityKey<T>? key});

  /// Reads the value of [key], or of the default key of [T]. Returns null
  /// when the key does not resolve. The runtime tracks the key even then.
  T? maybeGet<T>({TypedIdentityKey<T>? key});

  /// Publishes [value] under [key] and returns [value]. The value becomes
  /// visible when the activation commits. Throws `DuplicateKeyError` when the
  /// scope already has a publisher of [key].
  T publish<T>(T value, {required TypedIdentityKey<T> key});

  /// The values of the members of [key] in an unmodifiable set. With [strict],
  /// every member must resolve; otherwise only the active members are read.
  Set<T> readSet<T>(DiSetKey<T> key, {required bool strict});

  /// The selected entries of [key] in an unmodifiable map. With [strict], every
  /// id must resolve; otherwise only the resolved ids are read.
  Map<String, T> readMap<T>(DiMapKey<T> key, {required bool strict});

  /// Publishes [value] as the contribution of the running component to its
  /// set key.
  void contribute(Object? value);

  /// The token of the activation that runs the `Dependency`.
  CancelToken get cancellation;

  /// Creates a [CancelController] optionally linked to a [parent] token
  /// using the runtime's configured factory.
  CancelController createCancelController({CancelToken? parent});

  /// Whether the disposal of the owner of this activation was requested. A
  /// `Lazy` holder takes no new creation from then on.
  bool get ownerDisposalRequested;

  /// Whether the owning node of this activation started releasing or canceled
  /// its episode, so an in-flight `Lazy` creation cannot commit its value.
  bool get ownerReleasing;

  /// Throws `ActivationCanceledException` when the activation is canceled.
  void checkpoint();

  /// Checks whether all [requires] and [collectionKeys] of a selected branch
  /// resolve now; throws [BranchUnsatisfiedSignal] otherwise.
  void checkBranchKeys(
    Set<IdentityKey> requires,
    Set<DiCollectionKey<Object?>> collectionKeys,
  );

  /// Snapshots a conditional plain read [key] with optional semantics.
  ({bool present, Object? value}) snapshotOptional(IdentityKey key);

  /// Snapshots a conditional collection read [key] with optional elements and
  /// whether every visible contributor resolved.
  ({Object value, bool complete}) snapshotConditionalCollection(
    DiCollectionKey<Object?> key,
  );

  /// Runs [create] and records [dispose] in the journal so teardown and
  /// rollback undo it.
  FutureOr<A> acquire<A>(
    FutureOr<A> Function() create, {
    FutureOr<void> Function(A value)? dispose,
  });
}
