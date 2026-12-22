import 'package:fp_key/contract.dart';

import '../../model/exception.dart';
import '../../model/state.dart';

/// Creates a [ComponentNode] from the functions of one scope. Only the runtime
/// calls it.
ComponentNode<A> createComponentNode<A>({
  required Future<void> Function() dispose,
  required A Function() read,
  required bool Function() isActive,
  required Future<A> Function() whenActive,
  required NodeState Function() state,
}) => _RuntimeComponentNode<A>(
  dispose: dispose,
  read: read,
  isActive: isActive,
  whenActive: whenActive,
  state: state,
);

/// The node that a scope created from one declared component.
///
/// A `Component` is the immutable description, like a widget; a node is that
/// description created in one scope, like the element of a mounted widget. One
/// component declared in two scopes has two nodes. Get a node from
/// `Scope.node`, `Scope.nodes`, or `Scope.findNode`.
///
/// Implement this interface directly, or extend [ComponentNodeBase] to wrap and
/// override an existing node.
///
/// {@category Lifecycle}
abstract interface class ComponentNode<A> {
  /// The value of the committed activation.
  ///
  /// Throws `InactiveNodeException` in a phase other than
  /// [NodePhase.active], also while the release of the node runs.
  A get value;

  /// Whether the phase of this node is [NodePhase.active]. It is false while
  /// the release of the node runs.
  bool get isActive;

  /// Completes with the value when this node is active.
  ///
  /// It completes at once for a node in the phase [NodePhase.active], and
  /// otherwise when the
  /// node next commits an activation. It fails with
  /// `InactiveNodeException` when the node is disposed first. A
  /// failed automatic activation does not complete it, because a later
  /// activation can still succeed; read `Scope.errors` for the failure.
  /// Listen to the future before the node can be disposed, or Dart reports
  /// the failure as uncaught. Do not await it inside a `create` or a `dispose`
  /// function: it completes in a mutation, so the wait can last forever.
  Future<A> get whenActive;

  /// The required keys that do not resolve while this node is not active:
  /// `state.missing`.
  ///
  /// It is empty for an active or a disposed node, and for a node
  /// whose keys resolve but whose last activation failed.
  List<IdentityKey> get missing;

  /// The state of this node now, as an immutable value. It is the
  /// [NodeState] of this node in `Scope.state` of its scope. The read starts
  /// no mutation and changes no state. [isActive] is true only in the phase
  /// [NodePhase.active].
  NodeState get state;

  /// The failure of the last activation, while the phase of [state] is
  /// [NodePhase.activationFailed]; otherwise null:
  /// `state.activationException`.
  ///
  /// Its `cause` is the error that the activation threw, and its `stackTrace`
  /// is the stack trace of that error. `Scope.errors` reports the same
  /// failure once, and only to the listeners of that moment; this read
  /// returns it until the node activates again, waits for a key, or is
  /// disposed. The read starts no mutation and changes no state.
  ActivationException? get activationException;

  /// Disposes this node for good. Safe to call more than once.
  Future<void> dispose();
}

/// Delegating base class for OOP decoration and selective overriding over an
/// existing [ComponentNode].
///
/// {@category Lifecycle}
abstract base class ComponentNodeBase<A> implements ComponentNode<A> {
  /// Creates a node wrapper delegating to [delegate] by default.
  const ComponentNodeBase(this.delegate);

  /// The wrapped node receiving unoverridden calls.
  final ComponentNode<A> delegate;

  @override
  A get value => delegate.value;

  @override
  bool get isActive => delegate.isActive;

  @override
  Future<A> get whenActive => delegate.whenActive;

  @override
  List<IdentityKey> get missing => delegate.missing;

  @override
  NodeState get state => delegate.state;

  @override
  ActivationException? get activationException => delegate.activationException;

  @override
  Future<void> dispose() => delegate.dispose();
}

final class _RuntimeComponentNode<A> implements ComponentNode<A> {
  _RuntimeComponentNode({
    required Future<void> Function() dispose,
    required A Function() read,
    required bool Function() isActive,
    required Future<A> Function() whenActive,
    required NodeState Function() state,
  }) : _dispose = dispose,
       _read = read,
       _isActive = isActive,
       _whenActive = whenActive,
       _state = state;

  final Future<void> Function() _dispose;
  final A Function() _read;
  final bool Function() _isActive;
  final Future<A> Function() _whenActive;
  final NodeState Function() _state;

  @override
  A get value => _read();

  @override
  bool get isActive => _isActive();

  @override
  Future<A> get whenActive => _whenActive();

  @override
  List<IdentityKey> get missing => _state().missing;

  @override
  NodeState get state => _state();

  @override
  ActivationException? get activationException => _state().activationException;

  @override
  Future<void> dispose() => _dispose();
}
