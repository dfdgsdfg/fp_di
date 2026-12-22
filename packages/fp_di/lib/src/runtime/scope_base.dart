import 'dart:async';

import '../../contract.dart';

/// Delegating base class for OOP decoration and selective overriding over an
/// existing [Scope].
///
/// Extend this class and override only the members you want to customize (for
/// example, logging reads in [get], intercepting [initialize] or [dispose], or
/// wrapping [child] scopes). [initialize] delegates to [delegate] and completes
/// with `this` so wrapper identity is preserved.
///
/// {@category Declaration}
/// {@category Lifecycle}
abstract base class ScopeBase implements Scope {
  /// Creates a scope wrapper delegating unoverridden calls to [delegate].
  const ScopeBase(this.delegate);

  /// The underlying scope receiving delegated calls.
  final Scope delegate;

  @override
  Future<Scope> initialize() => delegate.initialize().then<Scope>((_) => this);

  @override
  Future<void> dispose({bool ignoreHolds = false}) =>
      delegate.dispose(ignoreHolds: ignoreHolds);

  @override
  DisposeHold disposeHold({String? debugLabel}) =>
      delegate.disposeHold(debugLabel: debugLabel);

  @override
  List<HoldState> get openHolds => delegate.openHolds;

  @override
  bool get isInitialized => delegate.isInitialized;

  @override
  bool get isDisposed => delegate.isDisposed;

  @override
  Module get module => delegate.module;

  @override
  ScopeState get state => delegate.state;

  @override
  Scope child({Module? module}) => delegate.child(module: module);

  @override
  T get<T>({TypedIdentityKey<T>? key}) => delegate.get<T>(key: key);

  @override
  T? maybeGet<T>({TypedIdentityKey<T>? key}) => delegate.maybeGet<T>(key: key);

  @override
  List<ComponentNode<Object?>> get nodes => delegate.nodes;

  @override
  ComponentNode<T> node<T>({required TypedIdentityKey<T> key}) =>
      delegate.node<T>(key: key);

  @override
  Future<T> getWhenAvailable<T>({TypedIdentityKey<T>? key}) =>
      delegate.getWhenAvailable<T>(key: key);

  @override
  ComponentNode<T>? findNode<T>({TypedIdentityKey<T>? key}) =>
      delegate.findNode<T>(key: key);

  @override
  String describe() => delegate.describe();

  @override
  int get revision => delegate.revision;

  @override
  Stream<DiException> get errors => delegate.errors;

  @override
  void addListener(void Function() listener) => delegate.addListener(listener);

  @override
  void removeListener(void Function() listener) =>
      delegate.removeListener(listener);
}
