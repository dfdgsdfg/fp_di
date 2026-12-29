import 'dart:async';

import 'package:fp_cancel/contract.dart';
import 'package:fp_key/contract.dart';

import '../../model/choice.dart';
import '../../model/component.dart';
import '../../model/dependency.dart';
import '../../model/exception.dart';
import '../../model/key.dart';
import '../../model/lazy.dart';
import 'cancellation.dart';
import 'context.dart';
import 'lease.dart';

/// Runs [component] in an activation. Only the runtime calls it.
FutureOr<A> runComponent<A>(Component<A> component, DiContext context) {
  final result = runDependency(dependencyOf(component), context);
  if (result is Future<A>) {
    return result.then((value) {
      final key = component.key;
      if (key != null) context.publish<A>(value, key: key);
      if (component.contributesTo != null) context.contribute(value);
      return value;
    });
  }
  final key = component.key;
  if (key != null) context.publish<A>(result, key: key);
  if (component.contributesTo != null) context.contribute(result);
  return result;
}

/// Runs [dependency] in an activation. Only the runtime calls it.
@pragma('vm:prefer-inline')
FutureOr<A> runDependency<A>(Dependency<A> dependency, DiContext context) =>
    _run<A>(dependencyStepOf(dependency), context);

/// The runner interpreter: runs [step] in an activation cleanly via `FutureOr`
/// so synchronous steps run inline without extra `async` frames, upgrading
/// to async only when a step returns a `Future`.
/// `dependency_program_test.dart` pins the call order and microtask history.
FutureOr<A> _run<A>(DependencyStep<A> step, DiContext context) {
  switch (step) {
    case final MapStep<Object?, Object?> n:
      final source = _run<Object?>(n.source, context);
      if (source is Future<Object?>) {
        return _finishMapAsync<A>(n, source, context);
      }
      context.checkpoint();
      return (n.hasDispose
              ? n.acquireWith(context.acquire, source)
              : n.apply(source))
          as FutureOr<A>;
    case final ZipStep<Object?, Object?> n:
      final left = _run<Object?>(n.left, context);
      if (left is Future<Object?>) {
        return _finishZipLeftAsync<A>(n, left, context);
      }
      context.checkpoint();
      final right = _run<Object?>(n.right, context);
      if (right is Future<Object?>) {
        return _finishZipRightAsync<A>(left, right);
      }
      return (left, right) as A;
    case final ZipMap2Step<Object?, Object?, Object?> n:
      final left = _run<Object?>(n.left, context);
      if (left is Future<Object?>) {
        return _finishZipMap2LeftAsync<A>(n, left, context);
      }
      context.checkpoint();
      final right = _run<Object?>(n.right, context);
      if (right is Future<Object?>) {
        return _finishZipMap2RightAsync<A>(n, left, right, context);
      }
      context.checkpoint();
      return (n.hasDispose
              ? n.acquireWith(context.acquire, left, right)
              : n.apply(left, right))
          as FutureOr<A>;
    case final ZipAllStep<Object?> n:
      final steps = n.steps;
      final values = List<Object?>.filled(steps.length, null);
      for (var i = 0; i < steps.length; i++) {
        if (i > 0) context.checkpoint();
        final res = _run<Object?>(steps[i], context);
        if (res is Future<Object?>) {
          return _finishZipAllAsync<A>(n, values, i, res, context);
        }
        values[i] = res;
      }
      if (n.isFused) {
        context.checkpoint();
        return (n.hasDispose
                ? n.acquireWith(context.acquire, values)
                : n.build(values))
            as FutureOr<A>;
      }
      return n.build(values) as FutureOr<A>;
    case final SelectStep<Object?, Object?> n:
      final choice = n.runSource(
        <T>(DependencyStep<T> s) => _run<T>(s, context),
      );
      if (choice is Future<DiChoice<Object?, Object?>>) {
        return _finishSelectAsync<A>(n, choice, context);
      }
      context.checkpoint();
      switch (choice) {
        case DiRight(:final value):
          return value as FutureOr<A>;
        case DiLeft(:final value):
          context.checkBranchKeys(n.onLeft.requires, n.onLeft.collectionKeys);
          final fn = n.runOnLeft(
            <T>(DependencyStep<T> s) => _run<T>(s, context),
          );
          if (fn is Future<Object?>) {
            return _finishSelectApplyAsync<A>(n, value, fn, context);
          }
          context.checkpoint();
          return (n.hasDispose
                  ? n.acquireWith(context.acquire, fn, value)
                  : n.apply(fn, value))
              as FutureOr<A>;
      }
    case final BranchStep<Object?, Object?, Object?> n:
      final choice = n.runSource(
        <T>(DependencyStep<T> s) => _run<T>(s, context),
      );
      if (choice is Future<DiChoice<Object?, Object?>>) {
        return _finishBranchAsync<A>(n, choice, context);
      }
      context.checkpoint();
      final bool isLeft;
      final Object? branchValue;
      switch (choice) {
        case DiLeft(:final value):
          isLeft = true;
          branchValue = value;
        case DiRight(:final value):
          isLeft = false;
          branchValue = value;
      }
      final branch = isLeft ? n.onLeft : n.onRight;
      context.checkBranchKeys(branch.requires, branch.collectionKeys);
      final fn = isLeft
          ? n.runOnLeft(<T>(DependencyStep<T> s) => _run<T>(s, context))
          : n.runOnRight(<T>(DependencyStep<T> s) => _run<T>(s, context));
      if (fn is Future<Object?>) {
        return _finishBranchApplyAsync<A>(n, isLeft, branchValue, fn, context);
      }
      context.checkpoint();
      if (isLeft) {
        return (n.hasDispose
                ? n.acquireLeftWith(context.acquire, fn, branchValue)
                : n.applyLeft(fn, branchValue))
            as FutureOr<A>;
      }
      return (n.hasDispose
              ? n.acquireRightWith(context.acquire, fn, branchValue)
              : n.applyRight(fn, branchValue))
          as FutureOr<A>;
    case ReadStep<A>():
      return context.require<A>(key: step.key);
    case CreateStep<A>():
      context.checkpoint();
      return step.hasDispose
          ? step.acquireWith(context.acquire)
          : step.create();
    case ReadAllStep<A>():
      return step.build(step.keys, context.require);
    case ReadAllMapStep<A>():
      return step.runWith(
        step.keys,
        context.require,
        context.checkpoint,
        context.acquire,
      );
    case final MaybeStep<Object?> n:
      return n.readWith(context.maybeGet) as A;
    case final ReadSetStep<Object?> n:
      return n.readWith(context.readSet) as A;
    case final ReadMapStep<Object?> n:
      return n.readWith(context.readMap) as A;
    case CancellationStep():
      return context.cancellation as A;
    case final LazyStep<Object?> n:
      return n.startWith(
            <T>(DependencyStep<T> source) => _startLazy<T>(source, context),
          )
          as FutureOr<A>;
  }
}

@pragma('vm:never-inline')
Future<A> _finishMapAsync<A>(
  MapStep<Object?, Object?> step,
  Future<Object?> pending,
  DiContext context,
) async {
  final value = await pending;
  context.checkpoint();
  return (step.hasDispose
          ? await step.acquireWith(context.acquire, value)
          : await step.apply(value))
      as A;
}

@pragma('vm:never-inline')
Future<A> _finishZipLeftAsync<A>(
  ZipStep<Object?, Object?> step,
  Future<Object?> pendingLeft,
  DiContext context,
) async {
  final left = await pendingLeft;
  context.checkpoint();
  final right = await _run<Object?>(step.right, context);
  return (left, right) as A;
}

@pragma('vm:never-inline')
Future<A> _finishZipRightAsync<A>(
  Object? left,
  Future<Object?> pendingRight,
) async {
  final right = await pendingRight;
  return (left, right) as A;
}

@pragma('vm:never-inline')
Future<A> _finishZipMap2LeftAsync<A>(
  ZipMap2Step<Object?, Object?, Object?> step,
  Future<Object?> pendingLeft,
  DiContext context,
) async {
  final left = await pendingLeft;
  context.checkpoint();
  final right = await _run<Object?>(step.right, context);
  context.checkpoint();
  return (step.hasDispose
          ? await step.acquireWith(context.acquire, left, right)
          : await step.apply(left, right))
      as A;
}

@pragma('vm:never-inline')
Future<A> _finishZipMap2RightAsync<A>(
  ZipMap2Step<Object?, Object?, Object?> step,
  Object? left,
  Future<Object?> pendingRight,
  DiContext context,
) async {
  final right = await pendingRight;
  context.checkpoint();
  return (step.hasDispose
          ? await step.acquireWith(context.acquire, left, right)
          : await step.apply(left, right))
      as A;
}

@pragma('vm:never-inline')
Future<A> _finishZipAllAsync<A>(
  ZipAllStep<Object?> step,
  List<Object?> values,
  int index,
  Future<Object?> pending,
  DiContext context,
) async {
  values[index] = await pending;
  final steps = step.steps;
  for (var i = index + 1; i < steps.length; i++) {
    context.checkpoint();
    values[i] = await _run<Object?>(steps[i], context);
  }
  if (step.isFused) {
    context.checkpoint();
    return (step.hasDispose
            ? await step.acquireWith(context.acquire, values)
            : await step.build(values))
        as A;
  }
  return await step.build(values) as A;
}

@pragma('vm:never-inline')
Future<A> _finishSelectAsync<A>(
  SelectStep<Object?, Object?> step,
  Future<DiChoice<Object?, Object?>> pending,
  DiContext context,
) async {
  final choice = await pending;
  context.checkpoint();
  switch (choice) {
    case DiRight(:final value):
      return value as A;
    case DiLeft(:final value):
      context.checkBranchKeys(step.onLeft.requires, step.onLeft.collectionKeys);
      final fnOrFuture = step.runOnLeft(
        <T>(DependencyStep<T> s) => _run<T>(s, context),
      );
      final fn = fnOrFuture is Future<Object?> ? await fnOrFuture : fnOrFuture;
      context.checkpoint();
      return (step.hasDispose
              ? await step.acquireWith(context.acquire, fn, value)
              : await step.apply(fn, value))
          as A;
  }
}

@pragma('vm:never-inline')
Future<A> _finishSelectApplyAsync<A>(
  SelectStep<Object?, Object?> step,
  Object? leftValue,
  Future<Object?> pendingFn,
  DiContext context,
) async {
  final fn = await pendingFn;
  context.checkpoint();
  return (step.hasDispose
          ? await step.acquireWith(context.acquire, fn, leftValue)
          : await step.apply(fn, leftValue))
      as A;
}

@pragma('vm:never-inline')
Future<A> _finishBranchAsync<A>(
  BranchStep<Object?, Object?, Object?> step,
  Future<DiChoice<Object?, Object?>> pending,
  DiContext context,
) async {
  final choice = await pending;
  context.checkpoint();
  final bool isLeft;
  final Object? branchValue;
  switch (choice) {
    case DiLeft(:final value):
      isLeft = true;
      branchValue = value;
    case DiRight(:final value):
      isLeft = false;
      branchValue = value;
  }
  final branch = isLeft ? step.onLeft : step.onRight;
  context.checkBranchKeys(branch.requires, branch.collectionKeys);
  final fnOrFuture = isLeft
      ? step.runOnLeft(<T>(DependencyStep<T> s) => _run<T>(s, context))
      : step.runOnRight(<T>(DependencyStep<T> s) => _run<T>(s, context));
  final fn = fnOrFuture is Future<Object?> ? await fnOrFuture : fnOrFuture;
  context.checkpoint();
  if (isLeft) {
    return (step.hasDispose
            ? await step.acquireLeftWith(context.acquire, fn, branchValue)
            : await step.applyLeft(fn, branchValue))
        as A;
  }
  return (step.hasDispose
          ? await step.acquireRightWith(context.acquire, fn, branchValue)
          : await step.applyRight(fn, branchValue))
      as A;
}

@pragma('vm:never-inline')
Future<A> _finishBranchApplyAsync<A>(
  BranchStep<Object?, Object?, Object?> step,
  bool isLeft,
  Object? branchValue,
  Future<Object?> pendingFn,
  DiContext context,
) async {
  final fn = await pendingFn;
  context.checkpoint();
  if (isLeft) {
    return (step.hasDispose
            ? await step.acquireLeftWith(context.acquire, fn, branchValue)
            : await step.applyLeft(fn, branchValue))
        as A;
  }
  return (step.hasDispose
          ? await step.acquireRightWith(context.acquire, fn, branchValue)
          : await step.applyRight(fn, branchValue))
      as A;
}

/// Reads the keys of [source] at activation and acquires a [LazyHolder] that
/// runs [source] on the first `Lazy.force`.
FutureOr<Lazy<A>> _startLazy<A>(DependencyStep<A> source, DiContext context) {
  final values = <IdentityKey, Object?>{
    for (final key in source.requires)
      key: context.require<Object?>(key: key as TypedIdentityKey<Object?>),
    for (final key in source.optional)
      key: context.maybeGet<Object?>(key: key as TypedIdentityKey<Object?>),
    for (final key in source.collectionKeys)
      key: _readCollection(context, key, true),
    for (final key in source.optionalCollectionKeys)
      key: _readCollection(context, key, false),
  };
  final absentKeys = <IdentityKey>{};
  for (final key in source.conditionalRequires) {
    final snap = context.snapshotOptional(key);
    if (snap.present) {
      values[key] = snap.value;
    } else {
      absentKeys.add(key);
      values.putIfAbsent(key, () => null);
    }
  }
  final incompleteCollections = <DiCollectionKey<Object?>>{};
  for (final key in source.conditionalCollectionKeys) {
    final snap = context.snapshotConditionalCollection(key);
    values[key] = snap.value;
    if (!snap.complete) incompleteCollections.add(key);
  }
  Future<Lease<A>> createDeferred() async {
    // Each creation is a child region of the owner: the owner's
    // cancellation reaches it, and its own failure stays in it.
    final snapshot = _SnapshotContext(
      values,
      absentKeys,
      incompleteCollections,
      context.createCancelController(parent: context.cancellation),
      context.createCancelController,
      () => context.ownerDisposalRequested,
      () => context.ownerReleasing,
    );
    try {
      snapshot.checkpoint();
      final result = _run<A>(source, snapshot);
      final value = result is Future<A> ? await result : result;
      snapshot.checkpoint();
      return Lease<A>(value: value, dispose: snapshot.releaseAll);
    } on Object catch (error, stackTrace) {
      snapshot.cancel(RuntimeCancelReason.failure);
      snapshot.dispose();
      // Keep the cause, and the releases that failed after it.
      final disposeFailures = await snapshot.releaseFailures();
      if (disposeFailures.isEmpty) rethrow;
      Error.throwWithStackTrace(
        _withRollbackFailures(error, stackTrace, disposeFailures),
        stackTrace,
      );
    }
  }

  return context.acquire<Lazy<A>>(
    () => LazyHolder<A>(
      createDeferred,
      () => context.ownerDisposalRequested,
      () => context.ownerReleasing,
    ),
    dispose: (holder) => (holder as LazyHolder<A>).release(),
  );
}

/// The value of a collection read, typed by its element type `Object?`, for
/// the snapshot of a lazy step.
Object _readCollection(
  DiContext context,
  DiCollectionKey<Object?> key,
  bool strict,
) => switch (key) {
  final DiSetKey<Object?> set => context.readSet<Object?>(set, strict: strict),
  final DiMapKey<Object?> map => context.readMap<Object?>(map, strict: strict),
};

/// Serves the values read at activation to the deferred steps of a lazy
/// `Dependency`, and owns what those steps create.
final class _SnapshotContext implements DiContext {
  _SnapshotContext(
    this._values,
    this._absentKeys,
    this._incompleteCollections,
    this._cancellationController,
    this._createCancelController,
    this._ownerClosed,
    this._ownerReleasing,
  );

  final bool Function() _ownerClosed;
  final bool Function() _ownerReleasing;

  @override
  bool get ownerDisposalRequested => _ownerClosed();

  @override
  bool get ownerReleasing =>
      _cancellationController.isCancelled || _ownerReleasing();

  final Map<IdentityKey, Object?> _values;
  final Set<IdentityKey> _absentKeys;
  final Set<DiCollectionKey<Object?>> _incompleteCollections;
  final CancelController _cancellationController;
  final CancelController Function({CancelToken? parent})
  _createCancelController;
  bool _controllerDisposed = false;

  @override
  CancelToken get cancellation => _cancellationController.token;

  @override
  CancelController createCancelController({CancelToken? parent}) =>
      _createCancelController(parent: parent);

  void cancel(RuntimeCancelReason reason) =>
      _cancellationController.cancel(reason.toCancelReason());

  void dispose() {
    if (_controllerDisposed) return;
    _controllerDisposed = true;
    _cancellationController.dispose();
  }

  @override
  void checkpoint() {
    if (_cancellationController.isCancelled) {
      throw ActivationCanceledException();
    }
  }

  @override
  void checkBranchKeys(
    Set<IdentityKey> requires,
    Set<DiCollectionKey<Object?>> collectionKeys,
  ) {
    for (final key in requires) {
      if (_absentKeys.contains(key)) throw UnavailableKeyException(key);
    }
    for (final key in collectionKeys) {
      if (_incompleteCollections.contains(key)) {
        throw UnavailableKeyException(key);
      }
    }
  }

  @override
  ({bool present, Object? value}) snapshotOptional(IdentityKey key) {
    if (_absentKeys.contains(key)) return (present: false, value: null);
    return (present: _values.containsKey(key), value: _values[key]);
  }

  @override
  ({Object value, bool complete}) snapshotConditionalCollection(
    DiCollectionKey<Object?> key,
  ) => (value: _values[key]!, complete: !_incompleteCollections.contains(key));

  final List<DisposeFunction> _releases = <DisposeFunction>[];

  @override
  T require<T>({TypedIdentityKey<T>? key}) {
    final actual = key ?? TypedIdentityKey<T>();
    if (_absentKeys.contains(actual)) throw UnavailableKeyException(actual);
    return _values[actual] as T;
  }

  @override
  T? maybeGet<T>({TypedIdentityKey<T>? key}) {
    final actual = key ?? TypedIdentityKey<T>();
    if (_absentKeys.contains(actual)) return null;
    return _values[actual] as T?;
  }

  @override
  T publish<T>(T value, {required TypedIdentityKey<T> key}) =>
      throw StateError('A Dependency never publishes.');

  @override
  Set<T> readSet<T>(DiSetKey<T> key, {required bool strict}) {
    if (strict && _incompleteCollections.contains(key)) {
      throw UnavailableKeyException(key);
    }
    return Set<T>.unmodifiable((_values[key]! as Set<Object?>).cast<T>());
  }

  @override
  Map<String, T> readMap<T>(DiMapKey<T> key, {required bool strict}) {
    if (strict && _incompleteCollections.contains(key)) {
      throw UnavailableKeyException(key);
    }
    return Map<String, T>.unmodifiable(
      (_values[key]! as Map<String, Object?>).cast<String, T>(),
    );
  }

  @override
  void contribute(Object? value) =>
      throw StateError('A Dependency never publishes.');

  @override
  FutureOr<B> acquire<B>(
    FutureOr<B> Function() create, {
    FutureOr<void> Function(B value)? dispose,
  }) {
    final leaseOrFuture = createLease(create, dispose);
    if (leaseOrFuture is Future<Lease<B>>) {
      return leaseOrFuture.then((lease) {
        _releases.add(lease.dispose);
        return lease.value;
      });
    }
    _releases.add(leaseOrFuture.dispose);
    return leaseOrFuture.value;
  }

  Future<void> releaseAll() async {
    dispose();
    final disposeFailures = await releaseFailures();
    if (disposeFailures.isNotEmpty) throw DisposeException(disposeFailures);
  }

  /// Releases in reverse order and returns the failures instead of throwing.
  Future<List<DisposeFailure>> releaseFailures() async {
    final disposeFailures = await releaseLeases(
      'Dependency.lazy',
      _releases.reversed.toList(),
    );
    _releases.clear();
    return disposeFailures;
  }
}

/// [error] of a failed `Lazy` creation with the [disposeFailures] of its
/// rollback.
Object _withRollbackFailures(
  Object error,
  StackTrace stackTrace,
  List<DisposeFailure> disposeFailures,
) => switch (error) {
  ActivationException() => ActivationException(
    error.cause,
    error.stackTrace,
    <DisposeFailure>[...error.rollbackFailures, ...disposeFailures],
  ),
  ActivationCanceledException() => ActivationCanceledException(
    cause: error.cause,
    stackTrace: error.stackTrace,
    rollbackFailures: <DisposeFailure>[
      ...error.rollbackFailures,
      ...disposeFailures,
    ],
  ),
  _ => ActivationException(error, stackTrace, disposeFailures),
};
