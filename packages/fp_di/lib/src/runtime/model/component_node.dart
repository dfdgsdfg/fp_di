import 'package:fp_key/contract.dart';

import '../../model/component_node.dart';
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
