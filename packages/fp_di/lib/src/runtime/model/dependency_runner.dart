import 'dart:async';

import '../../model/component.dart';
import '../../model/dependency.dart';
import '../../model/exception.dart';
import '../../model/key.dart';
import '../../model/lazy.dart';
import 'cancellation.dart';
import 'context.dart';
import 'lease.dart';

/// Runs [component] in an activation. Only the runtime calls it.
Future<A> runComponent<A>(Component<A> component, DiContext context) async {
  final value = await runDependency(dependencyOf(component), context);
  final key = component.key;
  if (key != null) context.publish<A>(value, key: key);
  if (component.contributesTo != null) context.contribute(value);
  return value;
}

/// Runs [dependency] in an activation. Only the runtime calls it.
Future<A> runDependency<A>(Dependency<A> dependency, DiContext context) =>
    _run<A>(dependencyStepOf(dependency), context);

/// The runner interpreter: runs [step] in an activation.
///
/// Each step is one `async` frame, and each child is one `await`, as the
/// closures of the former form were. A change of a suspension, a
/// `checkpoint`, or an `acquire` here moves a call to another microtask turn;
/// `dependency_program_test.dart` pins the history.
Future<A> _run<A>(DependencyStep<A> step, DiContext context) async {
  switch (step) {
    case final MapStep<Object?, Object?> n:
      final value = await _run<Object?>(n.source, context);
      context.checkpoint();
      return (n.hasDispose
              ? n.acquireWith(context.acquire, value)
              : n.apply(value))
          as FutureOr<A>;
    case final ZipStep<Object?, Object?> n:
      final a = await _run<Object?>(n.left, context);
      context.checkpoint();
      final b = await _run<Object?>(n.right, context);
      return (a, b) as A;
    case ReadStep<A>():
      return context.require<A>(key: step.key);
    case CreateStep<A>():
      context.checkpoint();
      return step.hasDispose
          ? step.acquireWith(context.acquire)
          : await step.create();
    case ReadAllStep<A>():
      return step.build(<Object?>[
        for (final key in step.keys) context.require<Object?>(key: key),
      ]);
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
          as Future<A>;
  }
}

/// Reads the keys of [source] at activation and acquires a [LazyHolder] that
/// runs [source] on the first `Lazy.force`.
Future<Lazy<A>> _startLazy<A>(DependencyStep<A> source, DiContext context) {
  final values = <DiKeyBase, Object?>{
    for (final key in source.requires)
      key: context.require<Object?>(key: key as DiKey<Object?>),
    for (final key in source.optional)
      key: context.maybeGet<Object?>(key: key as DiKey<Object?>),
    for (final key in source.collectionKeys)
      key: _readCollection(context, key, true),
    for (final key in source.optionalCollectionKeys)
      key: _readCollection(context, key, false),
  };
  Future<Lease<A>> createDeferred() async {
    // Each creation is a child region of the owner: the owner's
    // cancellation reaches it, and its own failure stays in it.
    final snapshot = _SnapshotContext(
      values,
      CancellationSource.child(context.cancellation),
      () => context.ownerDisposalRequested,
    );
    try {
      final value = await _run<A>(source, snapshot);
      return Lease<A>(value: value, dispose: snapshot.releaseAll);
    } on Object catch (error, stackTrace) {
      snapshot.cancellation.cancel(CancelReason.failure);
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
    () => LazyHolder<A>(createDeferred, () => context.ownerDisposalRequested),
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
  _SnapshotContext(this._values, this.cancellation, this._ownerClosed);

  final bool Function() _ownerClosed;

  @override
  bool get ownerDisposalRequested => _ownerClosed();

  final Map<DiKeyBase, Object?> _values;

  @override
  final CancellationSource cancellation;

  @override
  void checkpoint() {
    if (cancellation.isCanceled) throw ActivationCanceledException();
  }

  final List<DisposeFunction> _releases = <DisposeFunction>[];

  @override
  T require<T>({DiKey<T>? key}) => _values[key ?? DiKey<T>()] as T;

  @override
  T? maybeGet<T>({DiKey<T>? key}) => _values[key ?? DiKey<T>()] as T?;

  @override
  T publish<T>(T value, {required DiKey<T> key}) =>
      throw StateError('A Dependency never publishes.');

  @override
  Set<T> readSet<T>(DiSetKey<T> key, {required bool strict}) =>
      Set<T>.unmodifiable((_values[key]! as Set<Object?>).cast<T>());

  @override
  Map<String, T> readMap<T>(DiMapKey<T> key, {required bool strict}) =>
      Map<String, T>.unmodifiable(
        (_values[key]! as Map<String, Object?>).cast<String, T>(),
      );

  @override
  void contribute(Object? value) =>
      throw StateError('A Dependency never publishes.');

  @override
  Future<B> acquire<B>(
    FutureOr<B> Function() create, {
    FutureOr<void> Function(B value)? dispose,
  }) async {
    final lease = await createLease(create, dispose);
    _releases.add(lease.dispose);
    return lease.value;
  }

  Future<void> releaseAll() async {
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
